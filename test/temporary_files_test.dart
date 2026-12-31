import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/library/backup.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/temporary_files.dart';

void main() {
  late Directory root;
  late Directory cache;

  setUp(() {
    final base = Directory.systemTemp.createTempSync('temporary_files_test');
    root = Directory(p.join(base.path, 'lib'))..createSync();
    cache = Directory(p.join(base.path, 'cache'))..createSync();
  });
  tearDown(() => root.parent.deleteSync(recursive: true));

  File write(Directory dir, String path, [String content = 'x']) =>
      File(p.join(dir.path, path))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(content);

  test('finds copies and leftovers, and keeps everything else', () {
    write(root, 'f/talk.mp3');
    write(root, 'f/.talk/transcript.srt');
    write(root, 'f/.talk/transcription.opus', '12345');
    write(root, 'f/.talk/transcription.json');
    write(root, 'f/.talk/playback.m4a');
    write(root, 'f/.talk/.partial-playback.mkv');
    write(root, 'f/.talk/$transcriptPartsFile');
    write(root, 'f/.talk/.voiceover.en.parts.tmp.pcm');
    write(root, 'f/.talk/.voiceover.en.parts.tmp.json');
    write(root, 'f/.talk/.translation.pt-BR.parts.tmp.json');
    write(root, 'f/.talk/.onscreen.parts.tmp.json');
    write(root, 'f/.talk/.onscreen.read.tmp.json');
    write(root, 'f/.talk/.onscreen.parts.tmp/a-0.png');
    write(root, 'f/.talk/.onscreen.tmp/a-0.png');
    write(root, 'f/.talk.combine.tmp.mp3');
    write(root, 'f/.talk.split.notes.tmp/1.png');
    write(root, '.trash/1/.old/playback.mkv');
    write(root, '.languages.json');
    write(cache, 'share_out/talk.zip');
    write(cache, 'videos/1/talk.mp4');
    write(cache, 'videos/2/talk.mp4');

    final found = findTemporaryFiles(
      root.path,
      cache.path,
      keep: {p.join(cache.path, 'videos', '2')},
    );

    expect(
      [for (final f in found.paths) p.relative(f, from: root.parent.path)]
        ..sort(),
      [
        'cache/share_out',
        'cache/videos/1',
        'lib/.trash/1/.old/playback.mkv',
        'lib/f/.talk.combine.tmp.mp3',
        'lib/f/.talk.split.notes.tmp',
        'lib/f/.talk/.onscreen.read.tmp.json',
        'lib/f/.talk/.onscreen.tmp',
        'lib/f/.talk/.partial-playback.mkv',
        'lib/f/.talk/playback.m4a',
        'lib/f/.talk/transcription.json',
        'lib/f/.talk/transcription.opus',
      ],
    );
    expect(found.bytes, 15);
  });

  test('deleting them leaves the rest', () async {
    write(root, 'f/.talk/transcript.srt');
    write(root, 'f/.talk/transcription.opus');
    write(cache, 'share_out/talk.zip');

    await deleteTemporaryFiles(findTemporaryFiles(root.path, cache.path).paths);

    expect(
      File(p.join(root.path, 'f/.talk/transcript.srt')).existsSync(),
      true,
    );
    expect(
      File(p.join(root.path, 'f/.talk/transcription.opus')).existsSync(),
      false,
    );
    expect(cache.listSync(), isEmpty);
  });

  test('exports leave out the kept transcription audio', () {
    final library = Library(root);
    final recording = write(root, 'talk.mp3');
    write(root, '.talk/transcript.srt');
    write(root, '.talk/transcription.opus');
    write(root, '.talk/transcription.json');

    expect(
      [for (final f in recordingArchiveFiles(library, recording)) p.basename(f)]
        ..sort(),
      ['talk.mp3', 'transcript.srt'],
    );
  });
}
