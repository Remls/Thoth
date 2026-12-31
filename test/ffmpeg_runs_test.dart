import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/media/media_tools.dart';

/// Stands in for the ffmpeg plugin's Android side, which forgets the oldest
/// run when more than [_remembered] have started.
class _Plugin {
  _Plugin(this._messenger) {
    _messenger
      ..setMockMethodCallHandler(_methods, _answer)
      ..setMockStreamHandler(
        _events,
        MockStreamHandler.inline(onListen: (_, events) => _sink = events),
      );
  }

  static const _methods = MethodChannel('flutter.arthenica.com/ffmpeg_kit');
  static const _events = EventChannel('flutter.arthenica.com/ffmpeg_kit_event');

  final TestDefaultBinaryMessenger _messenger;
  MockStreamHandlerEventSink? _sink;

  var _remembered = 10;
  var _last = 0;
  int started = 0;
  final _known = <int, int?>{};

  /// The runs that have not ended.
  final running = <int>[];
  final cancelled = <int>[];

  /// Whether a run ends as soon as it starts.
  var isQuick = false;

  /// Hears of each run before it starts.
  void Function()? onCreate;

  void reset() {
    started = 0;
    running.clear();
    cancelled.clear();
    isQuick = false;
    onCreate = null;
  }

  Map<String, Object?> _map(int id) => {
    'sessionId': id,
    'type': 1,
    'command': '',
  };

  void end(int id, {int code = 0}) {
    running.remove(id);
    if (_known.containsKey(id)) _known[id] = code;
    _sink!.success({'FFmpegKitCompleteCallbackEvent': _map(id)});
  }

  Future<Object?> _answer(MethodCall call) async {
    final id = (call.arguments as Map?)?['sessionId'] as int?;
    if (id != null && call.method != 'cancelSession') {
      if (!_known.containsKey(id)) {
        throw PlatformException(code: 'SESSION_NOT_FOUND');
      }
    }
    switch (call.method) {
      case 'setSessionHistorySize':
        _remembered = (call.arguments as Map)['sessionHistorySize'] as int;
        if (_remembered >= 1000) throw PlatformException(code: 'TOO_MANY');
      case 'ffmpegSession':
        onCreate?.call();
        _known[++_last] = null;
        while (_known.length > _remembered) {
          _known.remove(_known.keys.first);
        }
        return _map(_last);
      case 'asyncFFmpegSessionExecute':
        started++;
        running.add(id!);
        if (isQuick) end(id);
      case 'cancelSession':
        cancelled.add(id!);
        if (running.contains(id)) end(id, code: 255);
      case 'getSession':
        return _map(id!);
      case 'abstractSessionGetReturnCode':
        return _known[id];
      case 'abstractSessionGetAllLogsAsString':
        return '';
      case 'getPlatform' || 'getArch' || 'getPackageName':
        return 'test';
      case 'isLTSBuild':
        return false;
    }
    return null;
  }
}

final isCancelled = isA<MediaException>().having(
  (e) => e.message,
  'message',
  'cancelled',
);

void main() {
  late _Plugin plugin;
  final from = File('a.pcm'), to = File('a.m4a');

  // The app connects to the plugin once.
  setUpAll(
    () => plugin = _Plugin(
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger,
    ),
  );
  setUp(() => plugin.reset());

  Future<void> settle() => pumpEventQueue(times: 200);

  test('a long run ends though many others started after it', () async {
    var ended = false;
    final long = FfmpegMediaTools().encodeSpeech(from, to);
    long.whenComplete(() => ended = true).ignore();
    await settle();
    final [id] = plugin.running;
    plugin.isQuick = true;
    final others = FfmpegMediaTools();
    for (var i = 0; i < 50; i++) {
      await others.encodeSpeech(from, to);
    }
    plugin.end(id);
    await settle();
    expect(ended, isTrue);
  });

  group('while a run could be forgotten', () {
    late Future<void> long;
    late int id;

    /// Starts short runs until they are held back.
    Future<List<Future<void>>> fill() async {
      long = FfmpegMediaTools().encodeSpeech(from, to);
      await settle();
      id = plugin.running.single;
      plugin.isQuick = true;
      final others = [
        for (var i = 0; i < 1200; i++)
          FfmpegMediaTools().encodeSpeech(from, to),
      ];
      for (var before = 0; before < plugin.started;) {
        before = plugin.started;
        await settle();
      }
      return others;
    }

    test('new ones wait for it to end', () async {
      final others = await fill();
      expect(plugin.started, inInclusiveRange(800, 998));
      plugin.end(id);
      await long;
      await Future.wait(others);
      expect(plugin.started, 1201);
    });

    test('one that waits can be cancelled', () async {
      final others = await fill();
      final tools = FfmpegMediaTools();
      final waiting = expectLater(
        tools.encodeSpeech(from, to),
        throwsA(isCancelled),
      );
      await settle();
      tools.cancel();
      await waiting;
      plugin.end(id);
      await long;
      await Future.wait(others);
      expect(plugin.started, 1201);
    });
  });

  test('a run cancelled while it runs fails as cancelled', () async {
    final tools = FfmpegMediaTools();
    final run = expectLater(tools.encodeSpeech(from, to), throwsA(isCancelled));
    await settle();
    tools.cancel();
    await run;
    expect(plugin.cancelled, hasLength(1));
  });

  test('a run cancelled before it starts never runs', () async {
    final tools = FfmpegMediaTools();
    plugin.onCreate = tools.cancel;
    await expectLater(tools.encodeSpeech(from, to), throwsA(isCancelled));
    expect(plugin.started, 0);
  });
}
