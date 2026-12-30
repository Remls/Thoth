import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:path/path.dart' as p;
import 'package:thoth/importing/craig_import.dart';
import 'package:thoth/jobs/job.dart';
import 'package:thoth/library/library.dart';
import 'package:thoth/library/recording_meta.dart';

import 'fake_media_tools.dart';

const link = (id: 'AbCdEf123456', key: 'k');

List<int> zipOf(Map<String, String> files) {
  final archive = Archive();
  for (final MapEntry(:key, :value) in files.entries) {
    archive.addFile(ArchiveFile.string(key, value));
  }
  return ZipEncoder().encode(archive);
}

/// Craig's site with a finished download of [zip], or answering every
/// request with [error] when given.
http.Client craigServing(List<int> zip, {String? error}) =>
    MockClient((req) async {
      if (error != null) {
        return http.Response(jsonEncode({'code': error}), 404);
      }
      return switch (req.url.path) {
        '/api/v1/recordings/AbCdEf123456' => http.Response(
          jsonEncode({
            'recording': {'startTime': '2026-01-02T03:04:05Z'},
            'users': [
              {'track': 1},
              {'track': 2},
            ],
            'duration': 10,
            'live': false,
          }),
          200,
        ),
        '/api/v1/recordings/AbCdEf123456/job' => http.Response(
          jsonEncode({
            'job': {
              'type': 'recording',
              'status': 'complete',
              'options': {'format': 'opus', 'container': 'zip'},
              'outputFileName': 'out.zip',
            },
          }),
          200,
        ),
        '/dl/out.zip' => http.Response.bytes(zip, 200),
        _ => http.Response('', 404),
      };
    });

void main() {
  late Directory root;
  late Library library;
  late Directory folder;
  late FakeMediaTools media;

  setUp(() {
    root = Directory.systemTemp.createTempSync('craig_import_test');
    library = Library(root);
    folder = Directory(p.join(root.path, 'calls'));
    media = FakeMediaTools();
  });

  tearDown(() => root.deleteSync(recursive: true));

  CraigImportJob job(http.Client client, {String name = 'call'}) =>
      CraigImportJob(
        library: library,
        link: link,
        folder: folder,
        outputStem: name,
        media: media,
        clientFactory: () => client,
        poll: Duration.zero,
      );

  List<String> filesIn(Directory dir) =>
      [for (final f in dir.listSync()) p.basename(f.path)]..sort();

  test('mixes the tracks in order and stores their speech times', () async {
    media.silencesByName['1-a.opus'] = [(start: 2, end: 4)];
    media.silencesByName['2-b.opus'] = [(start: 0, end: double.infinity)];
    final j = job(
      craigServing(
        zipOf({
          '2-b.opus': 'b' * 10,
          '1-a.opus': 'a' * 6,
          'info.txt': 'about',
          'raw.dat': 'raw',
          'inner/3-c.opus': 'c',
        }),
      ),
    );
    final statuses = <String>[];
    List<String>? whileMixing;
    j.addListener(() {
      statuses.add(j.status);
      if (j.status.startsWith('Mixing')) whileMixing ??= filesIn(folder);
    });
    await j.run();

    expect(j.state, JobState.done, reason: j.error);
    expect(statuses, contains('Mixing 2 tracks (0:10 of 0:10)'));
    expect(whileMixing, ['.call.craig.tmp']);
    expect(j.result!.path, p.join(folder.path, 'call.opus'));
    expect(media.calls, contains('mix speech 1-a.opus+2-b.opus'));
    expect(j.result!.readAsStringSync(), 'b' * 10);
    expect(readMeta(library, j.result!).importedAt, isNotNull);
    expect(
      readMeta(library, j.result!).importedFrom,
      'https://craig.horse/rec/AbCdEf123456?key=k',
    );
    final tracks = readMeta(library, j.result!).tracks;
    expect(
      {for (final t in tracks) t.name: t.speech},
      {
        '1-a': [(start: 0.0, end: 2.0), (start: 4.0, end: 6.0)],
        '2-b': <Span>[],
      },
    );
    expect(filesIn(folder), ['.call', 'call.opus']);
  });

  test('refuses a name already taken before asking Craig', () async {
    File(p.join(folder.path, 'call.mp3'))
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    var asked = false;
    final j = job(
      MockClient((_) async {
        asked = true;
        return http.Response('', 500);
      }),
    );
    await j.run();

    expect(j.state, JobState.failed);
    expect(j.error, 'A recording with that name already exists here');
    expect(asked, isFalse);
  });

  test('shows Craig\'s error and leaves nothing behind', () async {
    final j = job(craigServing(const [], error: 'invalid_key'));
    await j.run();

    expect(j.state, JobState.failed);
    expect(j.error, "The link's key is wrong");
    expect(filesIn(folder), isEmpty);
  });

  test('fails on a download with no tracks', () async {
    final j = job(craigServing(zipOf({'info.txt': 'about'})));
    await j.run();

    expect(j.state, JobState.failed);
    expect(j.error, 'The download from Craig has no tracks');
    expect(filesIn(folder), isEmpty);
  });

  test('stops when cancelled while Craig prepares the tracks', () async {
    late CraigImportJob j;
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/job') && req.method == 'GET') {
        j.cancel();
        return http.Response(
          jsonEncode({
            'job': {
              'type': 'recording',
              'status': 'running',
              'options': {'format': 'opus', 'container': 'zip'},
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'users': [
            {'track': 1},
          ],
          'live': false,
        }),
        200,
      );
    });
    j = job(client);
    await j.run();

    expect(j.state, JobState.cancelled);
    expect(filesIn(folder), isEmpty);
  });

  test('extractCraigTracks skips entries outside the top folder', () {
    final zip = File(p.join(root.path, 'x.zip'))
      ..writeAsBytesSync(
        zipOf({
          '10-j.flac': 'j',
          '2-b.flac': 'b',
          '../evil.flac': 'e',
          'dir/1-a.flac': 'a',
          'notes.txt': 'n',
        }),
      );
    final out = Directory(p.join(root.path, 'out'));
    expect(
      [for (final f in extractCraigTracks(zip, out)) p.basename(f.path)],
      ['2-b.flac', '10-j.flac'],
    );
    expect(filesIn(root), ['out', 'x.zip']);
  });
}
