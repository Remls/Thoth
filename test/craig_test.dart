import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:thoth/importing/craig.dart';
import 'package:thoth/ui/progress_text.dart';

const link = (id: 'AbCdEf123456', key: 'k-1');

Map<String, Object?> info({bool live = false, int users = 2}) => {
  'recording': {'id': link.id, 'startTime': '2026-01-02T03:04:05.000Z'},
  'users': [
    for (var i = 1; i <= users; i++) {'track': i, 'username': 'u$i'},
  ],
  'duration': 88.5,
  'live': live,
};

Map<String, Object?> job(
  String status, {
  String format = 'opus',
  String container = 'zip',
  Map<String, Object?>? state,
}) => {
  'id': 'j',
  'type': 'recording',
  'options': {'format': format, 'container': container},
  'status': status,
  'state': ?state,
  if (status == 'complete') ...{'outputFileName': 'out.zip', 'outputSize': 4},
};

/// A stand-in for Craig's site. Each GET of the job returns the next of
/// [jobs], repeating the last.
class FakeCraig {
  FakeCraig(this.jobs, {this.recording});

  final List<Map<String, Object?>?> jobs;
  final Map<String, Object?>? recording;
  final requests = <String>[];
  var _next = 0;

  /// How many API requests to turn away before answering.
  var refusals = 0;

  /// The Retry-After header of each refusal, or null for none.
  String? retryAfter;

  late final client = MockClient((req) async {
    requests.add('${req.method} ${req.url.path}');
    expect(req.url.host, 'craig.horse');
    if (req.url.path.startsWith('/api/')) {
      expect(req.url.queryParameters['key'], link.key);
      if (refusals > 0) {
        refusals--;
        return http.Response(
          jsonEncode({'code': 'rate_limited'}),
          429,
          headers: {'retry-after': ?retryAfter},
        );
      }
    }
    switch ((req.method, req.url.path)) {
      case ('GET', '/api/v1/recordings/AbCdEf123456'):
        return http.Response(jsonEncode(recording ?? info()), 200);
      case ('GET', '/api/v1/recordings/AbCdEf123456/job'):
        final j = jobs[_next < jobs.length ? _next++ : jobs.length - 1];
        return http.Response(jsonEncode({'job': j, 'streamOpen': false}), 200);
      case ('POST', '/api/v1/recordings/AbCdEf123456/job'):
        expect(jsonDecode(req.body), {
          'type': 'recording',
          'options': {'container': 'zip', 'format': 'opus'},
        });
        return http.Response(jsonEncode({'job': job('queued')}), 200);
      case ('GET', '/dl/out.zip'):
        return http.Response('ZIP!', 200);
    }
    return http.Response('', 404);
  });
}

void main() {
  late Directory dir;
  late File zip;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('craig_test');
    zip = File('${dir.path}/tracks.zip');
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Future<CraigInfo> fetch(FakeCraig craig, {List<String>? statuses}) =>
      fetchCraigTracks(
        CraigClient(craig.client),
        link,
        zip,
        poll: Duration.zero,
        onStatus: (text, {done, progress}) =>
            statuses?.add(statusLine(text, done: done)),
      );

  group('findCraigLink', () {
    test('finds the id and key in a link', () {
      expect(
        findCraigLink('https://craig.horse/rec/AbCdEf123456?key=k-1'),
        link,
      );
      expect(
        findCraigLink('Here: https://craig.horse/rec/AbCdEf123456?key=k-1 ok'),
        link,
      );
      expect(
        findCraigLink('https://www.craig.horse/rec/AbCdEf123456/?key=k-1'),
        link,
      );
    });

    test('ignores anything else', () {
      for (final text in [
        '',
        'craig.horse/rec/AbCdEf123456?key=k-1',
        'https://craig.horse/rec/AbCdEf123456',
        'https://craig.horse/rec/AbCdEf123456?key=',
        'https://craig.horse/rec/short?key=k',
        'https://craig.horse/rec/AbCdEf123456/x?key=k',
        'https://example.com/rec/AbCdEf123456?key=k',
        'ftp://craig.horse/rec/AbCdEf123456?key=k',
      ]) {
        expect(findCraigLink(text), isNull, reason: text);
      }
    });
  });

  test('reads the recording', () async {
    final craig = FakeCraig([null]);
    final read = await CraigClient(craig.client).info(link);
    expect(read.tracks, 2);
    expect(read.duration, 88.5);
    expect(read.live, isFalse);
    expect(read.startTime, DateTime.utc(2026, 1, 2, 3, 4, 5).toLocal());
  });

  test('asks for the tracks, waits, then downloads them', () async {
    final craig = FakeCraig([
      null,
      job('queued', state: {'position': 2}),
      job(
        'running',
        state: {
          'type': 'encoding',
          'tracks': {
            '1': {'progress': 100},
            '2': {'progress': 0},
          },
        },
      ),
      job('running'),
      job('complete'),
    ]);
    final statuses = <String>[];
    await fetch(craig, statuses: statuses);

    expect(zip.readAsStringSync(), 'ZIP!');
    expect(craig.requests.where((r) => r.startsWith('POST')), hasLength(1));
    expect(statuses.toSet(), {
      'Reading the recording',
      'Asking Craig for the tracks',
      'Craig is preparing the tracks (number 2 in line)',
      'Craig is preparing the tracks (encoding, 1 of 2 tracks done)',
      'Craig is preparing the tracks',
      'Downloading the tracks',
      'Downloading the tracks (4 of 4 B)',
    });
  });

  test('reuses tracks Craig has already made', () async {
    final craig = FakeCraig([job('complete')]);
    await fetch(craig);
    expect(craig.requests, [
      'GET /api/v1/recordings/AbCdEf123456',
      'GET /api/v1/recordings/AbCdEf123456/job',
      'GET /dl/out.zip',
    ]);
  });

  test(
    'waits out another kind of download, then asks for the tracks',
    () async {
      final craig = FakeCraig([
        job('running', container: 'mix', format: 'flac'),
        job('complete', container: 'mix', format: 'flac'),
        job('queued'),
        job('complete'),
      ]);
      final statuses = <String>[];
      await fetch(craig, statuses: statuses);
      expect(
        statuses,
        contains('Waiting for another download on Craig to finish'),
      );
      expect(craig.requests.where((r) => r.startsWith('POST')), hasLength(1));
      expect(zip.readAsStringSync(), 'ZIP!');
    },
  );

  test('fails when Craig cannot make the tracks it was asked for', () async {
    final craig = FakeCraig([null, job('running'), job('error')]);
    await expectLater(
      fetch(craig),
      throwsA(
        isA<CraigException>().having(
          (e) => e.message,
          'message',
          'Craig could not prepare the tracks',
        ),
      ),
    );
  });

  test('refuses a recording that is still going or empty', () async {
    for (final (recording, message) in [
      (info(live: true), 'still going'),
      (info(users: 0), 'no one'),
    ]) {
      final craig = FakeCraig([null], recording: recording);
      await expectLater(
        fetch(craig),
        throwsA(
          isA<CraigException>().having(
            (e) => e.message,
            'message',
            contains(message),
          ),
        ),
      );
      expect(craig.requests.where((r) => r.contains('/job')), isEmpty);
    }
  });

  test('turns Craig\'s error codes into messages', () async {
    for (final (code, status, message) in [
      ('invalid_key', 401, "The link's key is wrong"),
      ('no_rec', 404, 'Craig has no recording at this link'),
      ('recording_deleted', 404, 'This recording was deleted from Craig'),
      ('kitchen_down', 503, 'Craig cannot prepare downloads now'),
      (null, 500, 'Craig answered with HTTP 500'),
    ]) {
      final client = MockClient(
        (_) async =>
            http.Response(jsonEncode({'error': 'x', 'code': ?code}), status),
      );
      await expectLater(
        CraigClient(client).info(link),
        throwsA(
          isA<CraigException>().having(
            (e) => e.message,
            'message',
            startsWith(message),
          ),
        ),
      );
    }
  });

  test('a job already running when asking is waited for', () async {
    var posts = 0;
    var gets = 0;
    final client = MockClient((req) async {
      if (req.url.path.endsWith('/job') && req.method == 'POST') {
        posts++;
        return http.Response(
          jsonEncode({'error': 'x', 'code': 'job_exists'}),
          400,
        );
      }
      if (req.url.path.endsWith('/job')) {
        gets++;
        return http.Response(
          jsonEncode({'job': gets < 2 ? null : job('complete')}),
          200,
        );
      }
      if (req.url.path == '/dl/out.zip') return http.Response('ZIP!', 200);
      return http.Response(jsonEncode(info()), 200);
    });
    await fetchCraigTracks(
      CraigClient(client),
      link,
      zip,
      poll: Duration.zero,
      onStatus: (_, {done, progress}) {},
    );
    expect(posts, 1);
    expect(zip.readAsStringSync(), 'ZIP!');
  });

  test('waits as long as Craig asks, then tries again', () async {
    final craig = FakeCraig([job('complete')])
      ..refusals = 1
      ..retryAfter = '1';
    final statuses = <String>[];
    await fetch(craig, statuses: statuses);

    expect(zip.readAsStringSync(), 'ZIP!');
    expect(statuses, contains('Craig asked to wait (trying again in 1 s)'));
    expect(craig.requests.take(2), [
      'GET /api/v1/recordings/AbCdEf123456',
      'GET /api/v1/recordings/AbCdEf123456',
    ]);
  });

  test('a refusal without Retry-After asks for a minute', () async {
    final craig = FakeCraig([])..refusals = 1;
    await expectLater(
      CraigClient(craig.client).info(link),
      throwsA(
        isA<CraigBusy>().having(
          (e) => e.wait,
          'wait',
          const Duration(minutes: 1),
        ),
      ),
    );
  });

  test('stops when cancelled while waiting for Craig', () async {
    final craig = FakeCraig([job('complete')])
      ..refusals = 1
      ..retryAfter = '30';
    final statuses = <String>[];
    final watch = Stopwatch()..start();
    await expectLater(
      fetchCraigTracks(
        CraigClient(craig.client),
        link,
        zip,
        poll: Duration.zero,
        onStatus: (text, {done, progress}) =>
            statuses.add(statusLine(text, done: done)),
        cancelled: () => statuses.any((s) => s.startsWith('Craig asked')),
      ),
      throwsA(isA<CraigCancelled>()),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    expect(statuses.last, 'Craig asked to wait (trying again in 30 s)');
  });

  test('stops when cancelled', () async {
    final craig = FakeCraig([job('running')]);
    var polls = 0;
    await expectLater(
      fetchCraigTracks(
        CraigClient(craig.client),
        link,
        zip,
        poll: Duration.zero,
        onStatus: (_, {done, progress}) => polls++,
        cancelled: () => polls > 3,
      ),
      throwsA(isA<CraigCancelled>()),
    );
  });

  test('a short download fails', () async {
    final client = MockClient.streaming(
      (_, _) async => http.StreamedResponse(
        Stream.value(utf8.encode('ZI')),
        200,
        contentLength: 4,
      ),
    );
    await expectLater(
      CraigClient(client).download(
        const CraigJob(status: 'complete', outputFileName: 'out.zip'),
        zip,
      ),
      throwsA(
        isA<CraigException>().having(
          (e) => e.message,
          'message',
          'The download stopped before the end',
        ),
      ),
    );
  });
}
