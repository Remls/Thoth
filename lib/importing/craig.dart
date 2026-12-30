import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../ui/progress_text.dart';

class CraigException implements Exception {
  const CraigException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Thrown when Craig turns a request away until [wait] has passed.
class CraigBusy extends CraigException {
  const CraigBusy(this.wait)
    : super('Craig is turning away requests. Try again later');

  final Duration wait;
}

/// Thrown when [fetchCraigTracks] stops because it was cancelled.
class CraigCancelled implements Exception {
  const CraigCancelled();
}

/// A Craig recording's address: its id and the key that opens it.
typedef CraigLink = ({String id, String key});

/// The web address of the Craig recording [link].
String craigUrl(CraigLink link) =>
    Uri.https('craig.horse', '/rec/${link.id}', {'key': link.key}).toString();

final _recordingId = RegExp(r'^[A-Za-z0-9]{10,12}$');

/// The first Craig recording link in [text], or null when it has none.
CraigLink? findCraigLink(String text) {
  for (final word in text.split(RegExp(r'\s+'))) {
    final uri = Uri.tryParse(word);
    if (uri == null || !uri.isScheme('https') && !uri.isScheme('http')) {
      continue;
    }
    if (uri.host != 'craig.horse' && uri.host != 'www.craig.horse') continue;
    final segments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
    if (segments.length != 2 || segments.first != 'rec') continue;
    final id = segments.last;
    final key = uri.queryParameters['key'] ?? '';
    if (_recordingId.hasMatch(id) && key.isNotEmpty) {
      return (id: id, key: key);
    }
  }
  return null;
}

/// What Craig says about a recording.
class CraigInfo {
  const CraigInfo({
    required this.startTime,
    required this.tracks,
    required this.duration,
    required this.live,
  });

  factory CraigInfo.fromJson(Object? json) {
    final map = json is Map ? json : const {};
    final recording = map['recording'] is Map ? map['recording'] as Map : {};
    final start = recording['startTime'];
    final users = map['users'];
    final duration = map['duration'];
    return CraigInfo(
      startTime: start is String ? DateTime.tryParse(start)?.toLocal() : null,
      tracks: users is List ? users.whereType<Map>().length : 0,
      duration: duration is num ? duration.toDouble() : null,
      live: map['live'] == true,
    );
  }

  /// When recording began, in local time.
  final DateTime? startTime;

  /// How many speakers have a track.
  final int tracks;

  /// The length in seconds, when Craig knows it.
  final double? duration;

  /// Whether it is still recording.
  final bool live;
}

/// A download Craig is preparing or has prepared.
class CraigJob {
  const CraigJob({
    required this.status,
    this.type,
    this.format,
    this.container,
    this.outputFileName,
    this.outputSize,
    this.place,
    this.step,
    this.tracksDone,
    this.tracksTotal,
  });

  static CraigJob? fromJson(Object? json) {
    if (json is! Map || json['status'] is! String) return null;
    final options = json['options'] is Map ? json['options'] as Map : {};
    String? string(Object? value) => value is String ? value : null;
    final size = json['outputSize'];
    final state = json['state'] is Map ? json['state'] as Map : {};
    final position = state['position'];
    final tracks = state['tracks'] is Map
        ? (state['tracks'] as Map).values.whereType<Map>().toList()
        : null;
    return CraigJob(
      status: json['status'] as String,
      type: string(json['type']),
      format: string(options['format']),
      container: string(options['container']),
      outputFileName: string(json['outputFileName']),
      outputSize: size is int ? size : null,
      place: position is int ? position : null,
      step: string(state['type']),
      tracksDone: tracks
          ?.where((t) => t['progress'] is num && t['progress'] >= 100)
          .length,
      tracksTotal: tracks?.length,
    );
  }

  /// `idle`, `queued`, `running`, `complete`, `error` or `cancelled`.
  final String status;
  final String? type;
  final String? format;
  final String? container;
  final String? outputFileName;

  /// The size of the prepared file in bytes.
  final int? outputSize;

  /// The job's place in Craig's queue while queued, from 1.
  final int? place;

  /// What Craig is doing while running, such as `encoding` or `writing`.
  final String? step;

  /// How many of [tracksTotal] tracks Craig has finished while running.
  final int? tracksDone;
  final int? tracksTotal;

  /// What Craig is doing, in words, or null when it gives nothing.
  String? get detail {
    if (status == 'queued') {
      return place == null ? null : 'number $place in line';
    }
    final parts = [
      ?step,
      if (tracksTotal case final total? when total > 0)
        '$tracksDone of $total tracks done',
    ];
    return parts.isEmpty ? null : parts.join(', ');
  }

  bool get busy => status == 'queued' || status == 'running';

  /// Whether this job makes the separate tracks in [craigTrackFormat].
  bool get isTracks =>
      type == 'recording' && container == 'zip' && format == craigTrackFormat;
}

/// The format [CraigClient.startJob] asks for each track in.
const craigTrackFormat = 'opus';

/// Talks to Craig's download site at [base].
class CraigClient {
  CraigClient(this.client, {Uri? base})
    : base = base ?? Uri.parse('https://craig.horse');

  final http.Client client;
  final Uri base;

  Uri _api(CraigLink link, [String rest = '']) => base.replace(
    path: '/api/v1/recordings/${link.id}$rest',
    queryParameters: {'key': link.key},
  );

  Future<Object?> _json(http.Response res) async {
    Object? body;
    try {
      body = jsonDecode(res.body);
    } on FormatException {
      body = null;
    }
    if (res.statusCode == 200) return body;
    final code = body is Map ? body['code'] : null;
    if (res.statusCode == 429 || code == 'rate_limited') {
      final seconds = int.tryParse(res.headers['retry-after'] ?? '');
      throw CraigBusy(Duration(seconds: (seconds ?? 60).clamp(0, 600)));
    }
    throw CraigException(switch (code) {
      'invalid_key' || 'no_key' => "The link's key is wrong",
      'no_rec' || 'invalid_rec' => 'Craig has no recording at this link',
      'recording_deleted' => 'This recording was deleted from Craig',
      'rec_no_data' => 'Craig has no audio for this recording',
      'kitchen_down' => 'Craig cannot prepare downloads now. Try again later',
      _ => 'Craig answered with HTTP ${res.statusCode}',
    });
  }

  Future<CraigInfo> info(CraigLink link) async =>
      CraigInfo.fromJson(await _json(await client.get(_api(link))));

  /// The recording's latest download job, or null when it has none.
  Future<CraigJob?> job(CraigLink link) async {
    final body = await _json(await client.get(_api(link, '/job')));
    return CraigJob.fromJson(body is Map ? body['job'] : null);
  }

  /// Asks Craig to prepare the separate tracks as a zip of
  /// [craigTrackFormat] files. Returns null when another job is running.
  Future<CraigJob?> startJob(CraigLink link) async {
    final res = await client.post(
      _api(link, '/job'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode({
        'type': 'recording',
        'options': {'container': 'zip', 'format': craigTrackFormat},
      }),
    );
    if (res.statusCode == 400 && res.body.contains('"job_exists"')) {
      return null;
    }
    final body = await _json(res);
    return CraigJob.fromJson(body is Map ? body['job'] : null);
  }

  /// Downloads [job]'s file into [output], reporting the bytes received
  /// through [onProgress].
  Future<void> download(
    CraigJob job,
    File output, {
    void Function(int done, int? total)? onProgress,
    bool Function()? cancelled,
  }) async {
    final name = job.outputFileName;
    if (name == null) throw const CraigException('Craig gave no file');
    final res = await client.send(
      http.Request('GET', base.replace(path: '/dl/$name')),
    );
    if (res.statusCode != 200) {
      throw CraigException('The download failed with HTTP ${res.statusCode}');
    }
    final total = res.contentLength ?? job.outputSize;
    final sink = output.openWrite();
    var done = 0;
    try {
      await for (final chunk in res.stream) {
        if (cancelled?.call() ?? false) throw const CraigCancelled();
        sink.add(chunk);
        done += chunk.length;
        onProgress?.call(done, total);
      }
    } finally {
      await sink.close();
    }
    if (total != null && total > 0 && done != total) {
      throw const CraigException('The download stopped before the end');
    }
  }
}

/// Gets the separate tracks of the recording at [link] from Craig into
/// [zip]. Reuses a finished download of the tracks, waits for one being
/// made, and otherwise asks Craig to make one, checking every [poll].
/// When Craig turns a request away, waits as long as it asks and tries
/// again. [onStatus] gets a line about what is happening and, while
/// downloading, how much is done from 0 to 1. Throws [CraigCancelled] once
/// [cancelled] returns true.
Future<CraigInfo> fetchCraigTracks(
  CraigClient craig,
  CraigLink link,
  File zip, {
  required void Function(String status, double? progress) onStatus,
  bool Function()? cancelled,
  Duration poll = const Duration(seconds: 5),
}) async {
  void check() {
    if (cancelled?.call() ?? false) throw const CraigCancelled();
  }

  Future<T> patiently<T>(Future<T> Function() request) async {
    while (true) {
      try {
        return await request();
      } on CraigBusy catch (busy) {
        for (var left = busy.wait.inSeconds; left > 0; left--) {
          onStatus('Craig asked to wait (trying again in $left s)', null);
          check();
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        check();
      }
    }
  }

  onStatus('Reading the recording', null);
  final info = await patiently(() => craig.info(link));
  if (info.live) {
    throw const CraigException(
      'This recording is still going. Import it once it has ended',
    );
  }
  if (info.tracks == 0) {
    throw const CraigException('This recording has no one in it');
  }

  var started = false;
  while (true) {
    check();
    final job = await patiently(() => craig.job(link));
    if (job != null && job.isTracks && job.status == 'complete') {
      onStatus('Downloading the tracks', 0);
      final throttle = Throttle();
      await craig.download(
        job,
        zip,
        cancelled: cancelled,
        onProgress: (done, total) {
          if (!throttle.ready && done != total) return;
          final known = total != null && total > 0;
          onStatus(
            known
                ? 'Downloading the tracks (${formatBytesOf(done, total)})'
                : 'Downloading the tracks (${formatBytes(done)})',
            known ? done / total : null,
          );
        },
      );
      return info;
    }
    if (job != null && job.busy) {
      final waiting = job.isTracks
          ? 'Craig is preparing the tracks'
          : 'Waiting for another download on Craig to finish';
      final detail = job.detail;
      onStatus(detail == null ? waiting : '$waiting ($detail)', null);
    } else if (started && job != null && job.isTracks) {
      throw const CraigException('Craig could not prepare the tracks');
    } else {
      onStatus('Asking Craig for the tracks', null);
      if (await patiently(() => craig.startJob(link)) != null) started = true;
    }
    check();
    await Future<void>.delayed(poll);
  }
}
