import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:thoth/updates.dart';

void main() {
  test('latestRelease reads the version, notes and files', () async {
    late http.Request sent;
    final client = MockClient((req) async {
      sent = req;
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'tag_name': 'v2.2.0',
            'body': 'Fixes:\n* A fix',
            'html_url': 'https://github.com/Remls/Thoth/releases/tag/v2.2.0',
            'assets': [
              {
                'name': 'app-arm64-v8a-release.apk',
                'browser_download_url': 'https://example.test/arm64.apk',
                'size': 1234,
              },
            ],
          }),
        ),
        200,
      );
    });

    final release = await latestRelease(client);

    expect(sent.url.path, '/repos/Remls/Thoth/releases/latest');
    expect(release.version, '2.2.0');
    expect(release.notes, 'Fixes:\n* A fix');
    expect(release.page, endsWith('/v2.2.0'));
    expect(release.assets.single, (
      name: 'app-arm64-v8a-release.apk',
      url: 'https://example.test/arm64.apk',
      size: 1234,
    ));
  });

  test('latestRelease fails on an error status', () async {
    final client = MockClient((_) async => http.Response('', 404));
    expect(latestRelease(client), throwsA(isA<UpdateException>()));
  });

  test('isNewerVersion compares dotted numbers', () {
    expect(isNewerVersion('2.2.0', '2.1.0'), isTrue);
    expect(isNewerVersion('2.10.0', '2.9.3'), isTrue);
    expect(isNewerVersion('3', '2.9.9'), isTrue);
    expect(isNewerVersion('2.1.0', '2.1.0'), isFalse);
    expect(isNewerVersion('2.1', '2.1.0'), isFalse);
    expect(isNewerVersion('2.0.9', '2.1.0'), isFalse);
    expect(isNewerVersion('2.1.0+17', '2.1.0'), isFalse);
  });

  test('apkFor picks the build for the first CPU type it has', () {
    const release = AppRelease(
      version: '2.2.0',
      notes: '',
      page: '',
      assets: [
        (name: 'Thoth-2.2.0-armeabi-v7a.apk', url: 'v7a', size: 1),
        (name: 'Thoth-2.2.0-arm64-v8a.apk', url: 'arm64', size: 1),
      ],
    );
    expect(apkFor(release, ['arm64-v8a', 'armeabi-v7a'])?.url, 'arm64');
    expect(apkFor(release, ['x86_64', 'armeabi-v7a'])?.url, 'v7a');
    expect(apkFor(release, ['x86_64']), isNull);
  });

  test('downloadUpdate saves the file and reports progress', () async {
    final cache = Directory.systemTemp.createTempSync('updates_test');
    addTearDown(() => cache.deleteSync(recursive: true));
    File('${cache.path}/updates/old.apk')
      ..createSync(recursive: true)
      ..writeAsStringSync('old');
    final client = MockClient.streaming((req, _) async {
      return http.StreamedResponse(
        Stream.fromIterable([
          [1, 2],
          [3],
        ]),
        200,
        contentLength: 3,
      );
    });
    final reports = <(int, int)>[];

    final apk = await downloadUpdate(
      client,
      (
        name: 'Thoth-2.2.0-arm64-v8a.apk',
        url: 'https://example.test/a',
        size: 3,
      ),
      cache,
      onProgress: (done, total) => reports.add((done, total)),
    );

    expect(apk.readAsBytesSync(), [1, 2, 3]);
    expect(reports, [(2, 3), (3, 3)]);
    expect(File('${cache.path}/updates/old.apk').existsSync(), isFalse);
  });

  test('downloadUpdate fails when the download stops early', () async {
    final cache = Directory.systemTemp.createTempSync('updates_test');
    addTearDown(() => cache.deleteSync(recursive: true));
    final client = MockClient.streaming((req, _) async {
      return http.StreamedResponse(
        Stream.fromIterable([
          [1],
        ]),
        200,
        contentLength: 3,
      );
    });
    expect(
      downloadUpdate(client, (
        name: 'x.apk',
        url: 'https://example.test/a',
        size: 3,
      ), cache),
      throwsA(isA<UpdateException>()),
    );
  });
}
