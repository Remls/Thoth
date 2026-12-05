import 'dart:convert';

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
}
