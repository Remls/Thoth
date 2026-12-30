import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/playback/artwork.dart';

class FakeArtworkSource implements ArtworkSource {
  bool has = true;
  final calls = <String>[];

  @override
  Future<bool> extract(File file, File output, {required bool video}) async {
    calls.add('extract ${p.basename(file.path)} $video');
    if (has) output.writeAsStringSync('picture');
    return has;
  }

  @override
  Future<void> writeDefault(File output) async {
    calls.add('default');
    output.writeAsStringSync('default');
  }
}

void main() {
  late Directory root;
  late FakeArtworkSource source;
  late Artwork artwork;
  late File clip;

  setUp(() {
    root = Directory.systemTemp.createTempSync('artwork_test');
    source = FakeArtworkSource();
    artwork = Artwork(Directory(p.join(root.path, 'art')), source);
    clip = File(p.join(root.path, 'clip.mp4'))..writeAsStringSync('video');
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('takes a picture from a file once and keeps it', () async {
    final art = await artwork.of(clip, video: true);
    expect(File.fromUri(art).readAsStringSync(), 'picture');
    expect(p.basename(art.path), artworkName(clip));
    expect(await artwork.of(clip, video: true), art);
    expect(source.calls, ['extract clip.mp4 true']);
    expect(artwork.dir.listSync(), hasLength(1));
  });

  test('a changed file gets a new picture', () async {
    final before = await artwork.of(clip, video: true);
    clip.writeAsStringSync('a longer video');
    final after = await artwork.of(clip, video: true);
    expect(after, isNot(before));
    expect(source.calls, hasLength(2));
  });

  test('a file with no picture gets the default one, drawn once', () async {
    source.has = false;
    final talk = File(p.join(root.path, 'talk.mp3'))..writeAsStringSync('a');
    final art = await artwork.of(talk, video: false);
    expect(File.fromUri(art).readAsStringSync(), 'default');
    expect(await artwork.of(clip, video: true), art);
    expect(source.calls, [
      'extract talk.mp3 false',
      'default',
      'extract clip.mp4 true',
    ]);
    expect(artwork.dir.listSync(), hasLength(1));
  });
}
