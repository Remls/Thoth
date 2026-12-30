import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../media/cores.dart';
import 'text_line.dart';

/// Gets the [lines] of the picture at [index].
typedef OnLines = void Function(int index, List<TextLine> lines);

/// Finds where there is text in pictures.
abstract class TextFinder {
  /// Looks through [pictures], a file or pipe of raw RGB pictures one after
  /// another. [width] and [height] are multiples of [textFinderStep]. Ends
  /// early once [stop] is called.
  Future<void> find(
    File pictures, {
    required int width,
    required int height,
    required OnLines onLines,
  });

  void stop();
}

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
  Future<void> find(
    File pictures, {
    required int width,
    required int height,
    required OnLines onLines,
  }) async {
    final stop = _stop = calloc<Uint8>();
    final found = ReceivePort();
    final all = found
        .takeWhile((message) => message != null)
        .cast<(int, List<TextLine>)>()
        .forEach((message) => onLines(message.$1, message.$2));
    try {
      await _findApart((
        library: library,
        layers: await _asset('model.param'),
        weights: await _asset('model.bin'),
        pictures: pictures.path,
        width: width,
        height: height,
        stop: stop.address,
        found: found.sendPort,
      ));
      await all;
    } finally {
      found.close();
      _stop = null;
      calloc.free(stop);
    }
  }

  Future<Uint8List> _asset(String name) async =>
      Uint8List.sublistView(await rootBundle.load('assets/text_finder/$name'));

  @override
  void stop() => _stop?.value = 1;
}

typedef _Request = ({
  String library,
  Uint8List layers,
  Uint8List weights,
  String pictures,
  int width,
  int height,

  /// The address of a byte that is not 0 once the work should stop.
  int stop,

  /// Gets the arguments of [OnLines], then null at the end.
  SendPort found,
});

Future<void> _findApart(_Request request) => Isolate.run(() => _find(request));

/// The most threads that make the model faster.
const _maxThreads = 4;

void _find(_Request request) {
  final stop = Pointer<Uint8>.fromAddress(request.stop);
  final width = request.width, height = request.height;
  final layers = request.layers, weights = request.weights;
  using((arena) {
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
    final input = File(request.pictures).openSync();
    arena.onReleaseAll(input.closeSync);
    for (var index = 0; stop.value == 0; index++) {
      if (!_fill(input, bytes)) break;
      if (finder.run(model, picture, width, height, map) != 0) {
        throw const TextFinderException('could not look for text');
      }
      request.found.send((index, linesIn(likelihoods, width)));
    }
  });
  request.found.send(null);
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
