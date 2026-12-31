import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../media/cores.dart';
import 'ignored_area.dart';
import 'rgb_picture.dart';
import 'screen_text.dart';
import 'text_block.dart';
import 'text_line.dart';
import 'text_tracker.dart';

/// Finds the text in the stills of a video.
abstract class TextFinder {
  /// Looks through [stills], a file or pipe of raw RGB pictures one after
  /// another, [stillsPerSecond] of them a second. [width] and [height] are
  /// multiples of [textFinderStep]. [keepLong] keeps text that shows for most
  /// of them. Lines mostly in [ignored], timed from the first still, are left
  /// out. [onStill] gets how many are done, and [onEnd] is called after the
  /// last, before the times are worked out. Ends early once [stop] is called.
  Future<List<TextTrack>> find(
    File stills, {
    required int width,
    required int height,
    bool keepLong = false,
    List<IgnoredArea> ignored = const [],
    void Function(int done)? onStill,
    void Function()? onEnd,
  });

  /// Finds the text in the raw RGB picture [frame], or takes [box] of it as one
  /// text, and follows it through [stills], of which the first [before] come
  /// before it and the next one is the same picture. The tracks have [before]
  /// as their only moment.
  Future<List<TextTrack>> findAt(
    Uint8List frame,
    File stills, {
    required int before,
    required int width,
    required int height,
    ScreenBox? box,
    void Function(int done)? onStill,
  });

  void stop();
}

/// How many stills of a video are looked at a second.
const stillsPerSecond = 5;

/// What the sides of a [TextFinder]'s pictures are multiples of.
const textFinderStep = 32;

class TextFinderException implements Exception {
  const TextFinderException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Runs PP-OCRv5's detection model with ncnn, in an isolate of its own.
class NcnnTextFinder implements TextFinder {
  NcnnTextFinder({this.library = 'libtextfinder.so'});

  /// A file name or path.
  final String library;

  Pointer<Uint8>? _stop;

  @override
  Future<List<TextTrack>> find(
    File stills, {
    required int width,
    required int height,
    bool keepLong = false,
    List<IgnoredArea> ignored = const [],
    void Function(int done)? onStill,
    void Function()? onEnd,
  }) => _run(
    stills,
    width: width,
    height: height,
    keepLong: keepLong,
    ignored: ignored,
    onStill: onStill,
    onEnd: onEnd,
  );

  @override
  Future<List<TextTrack>> findAt(
    Uint8List frame,
    File stills, {
    required int before,
    required int width,
    required int height,
    ScreenBox? box,
    void Function(int done)? onStill,
  }) => _run(
    stills,
    width: width,
    height: height,
    from: (frame: frame, before: before, box: box),
    onStill: onStill,
  );

  Future<List<TextTrack>> _run(
    File stills, {
    required int width,
    required int height,
    bool keepLong = false,
    List<IgnoredArea> ignored = const [],
    _Frame? from,
    void Function(int done)? onStill,
    void Function()? onEnd,
  }) async {
    final stop = _stop = calloc<Uint8>();
    final done = ReceivePort();
    done.cast<int?>().listen(
      (count) => count == null ? onEnd?.call() : onStill?.call(count),
    );
    try {
      return await _findApart((
        library: library,
        layers: await _asset('model.param'),
        weights: await _asset('model.bin'),
        stills: stills.path,
        width: width,
        height: height,
        keepLong: keepLong,
        ignored: ignored,
        from: from,
        stop: stop.address,
        done: done.sendPort,
      ));
    } finally {
      done.close();
      _stop = null;
      calloc.free(stop);
    }
  }

  Future<Uint8List> _asset(String name) async =>
      Uint8List.sublistView(await rootBundle.load('assets/text_finder/$name'));

  @override
  void stop() => _stop?.value = 1;
}

/// A picture whose text is followed, or only what is in [box] of it, and how
/// many of the stills come [before] it.
typedef _Frame = ({Uint8List frame, int before, ScreenBox? box});

typedef _Request = ({
  String library,
  Uint8List layers,
  Uint8List weights,
  String stills,
  int width,
  int height,
  bool keepLong,
  List<IgnoredArea> ignored,

  /// Null looks through all of the stills.
  _Frame? from,

  /// The address of a byte that is not 0 once the work should stop.
  int stop,

  /// Gets how many stills are done, once a second of the video, and null after
  /// the last.
  SendPort done,
});

Future<List<TextTrack>> _findApart(_Request request) =>
    Isolate.run(() => _find(request));

/// The most threads that make the model faster.
const _maxThreads = 4;

List<TextTrack> _find(_Request request) {
  final stop = Pointer<Uint8>.fromAddress(request.stop);
  final width = request.width, height = request.height;
  final layers = request.layers, weights = request.weights;
  return using((arena) {
    final finder = _Library(DynamicLibrary.open(request.library));
    final affinity = CoreAffinity(arena);
    arena.onReleaseAll(affinity.restore);
    final layersText = arena<Uint8>(layers.length + 1);
    layersText.asTypedList(layers.length + 1)
      ..setAll(0, layers)
      ..last = 0;
    final weightsData = arena<Uint8>(weights.length);
    weightsData.asTypedList(weights.length).setAll(0, weights);
    final model = finder.load(
      layersText.cast(),
      weightsData,
      min(_maxThreads, affinity.useFastCores(share: 0.6)),
    );
    if (model == nullptr) {
      throw const TextFinderException('could not load the text finder');
    }
    arena.onReleaseAll(() => finder.free(model));

    final size = width * height * 3;
    final picture = arena<Uint8>(size);
    final bytes = picture.asTypedList(size);
    final map = arena<Float>(width * height);
    final likelihoods = map.asTypedList(width * height);
    final input = File(request.stills).openSync();
    arena.onReleaseAll(input.closeSync);
    final still = RgbPicture(bytes, width, height);
    List<TextLine> linesNow() {
      if (finder.run(model, picture, width, height, map) != 0) {
        throw const TextFinderException('could not look for text');
      }
      return [
        for (final line in linesIn(likelihoods, width))
          line.tinted(still.tintOf(line)),
      ];
    }

    if (request.from case final from?) {
      bytes.setAll(0, from.frame);
      final lines = linesNow();
      final frame = still.gray;
      Iterable<GrayPicture> stills() sync* {
        for (var done = 1; stop.value == 0 && _fill(input, bytes); done++) {
          if (done % stillsPerSecond == 0) request.done.send(done);
          yield still.gray;
        }
      }

      return followFrom(
        frame,
        lines,
        stills(),
        before: from.before,
        box: from.box,
      );
    }
    final tracker = TextTracker(every: stillsPerSecond);
    for (var index = 0; stop.value == 0 && _fill(input, bytes); index++) {
      if (!tracker.isDue) {
        tracker.add(still, const []);
        continue;
      }
      tracker.add(
        still,
        blocksOf(
          linesOutside(
            request.ignored,
            index / stillsPerSecond,
            linesNow(),
            width,
            height,
          ),
        ),
      );
      request.done.send(index + 1);
    }
    request.done.send(null);
    return tracker.finish(
      keepLong: request.keepLong,
      isStopped: () => stop.value != 0,
    );
  });
}

/// Whether [input] had enough left to fill [bytes].
bool _fill(RandomAccessFile input, Uint8List bytes) {
  var at = 0;
  while (at < bytes.length) {
    final count = input.readIntoSync(bytes, at);
    if (count == 0) return false;
    at += count;
  }
  return true;
}

final class _Model extends Opaque {}

/// The C interface in `tool/text_finder/text_finder.cpp`.
class _Library {
  _Library(DynamicLibrary library)
    : load = library
          .lookupFunction<
            Pointer<_Model> Function(Pointer<Char>, Pointer<Uint8>, Int),
            Pointer<_Model> Function(Pointer<Char>, Pointer<Uint8>, int)
          >('text_finder_load'),
      run = library
          .lookupFunction<
            Int Function(
              Pointer<_Model>,
              Pointer<Uint8>,
              Int,
              Int,
              Pointer<Float>,
            ),
            int Function(
              Pointer<_Model>,
              Pointer<Uint8>,
              int,
              int,
              Pointer<Float>,
            )
          >('text_finder_run'),
      free = library
          .lookupFunction<
            Void Function(Pointer<_Model>),
            void Function(Pointer<_Model>)
          >('text_finder_free');

  final Pointer<_Model> Function(
    Pointer<Char> layers,
    Pointer<Uint8> weights,
    int threads,
  )
  load;
  final int Function(
    Pointer<_Model>,
    Pointer<Uint8> rgb,
    int width,
    int height,
    Pointer<Float> map,
  )
  run;
  final void Function(Pointer<_Model>) free;
}
