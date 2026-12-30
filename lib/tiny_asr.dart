import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'spoken_words.dart';

/// Called with the [words] heard since the last call, in order, once the
/// first [seconds] of the audio are done.
typedef OnHeard = void Function(List<SpokenWord> words, double seconds);

/// Recognizes the speech in one file of audio.
abstract class SpeechRecognizer {
  /// Recognizes [audio], raw 16-bit mono at [speechSampleRate], in
  /// [language] with the speech model in [model] and the one that finds
  /// speech in [finder]. Words in [context] are more likely to be heard.
  /// Ends early once [stop] is called.
  Future<void> recognize(
    File audio, {
    required File model,
    required File finder,
    required String language,
    required String context,
    required OnHeard onHeard,
  });

  void stop();
}

/// The sample rate a [SpeechRecognizer] takes.
const speechSampleRate = 16000;

class SpeechRecognizerException implements Exception {
  const SpeechRecognizerException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The language codes TinyASR's models spell differently.
const _codes = {
  'ku': 'ku-Kurmanji',
  'ckb': 'ku-Sorani',
  'nb': 'no-Bokmål',
  'nn': 'no-Nynorsk',
};

/// A [SpeechRecognizer] that runs TinyASR in an isolate of its own.
class TinyAsr implements SpeechRecognizer {
  TinyAsr({this.library = 'libtinyasr.so'});

  /// The TinyASR library's file name or path.
  final String library;

  Pointer<Uint8>? _stop;

  @override
  Future<void> recognize(
    File audio, {
    required File model,
    required File finder,
    required String language,
    required String context,
    required OnHeard onHeard,
  }) async {
    final stop = _stop = calloc<Uint8>();
    final heard = ReceivePort();
    final all = heard
        .takeWhile((message) => message != null)
        .cast<(List<SpokenWord>, double)>()
        .forEach((message) => onHeard(message.$1, message.$2));
    try {
      await _recognizeApart((
        library: library,
        audio: audio.path,
        model: model.path,
        finder: finder.path,
        language: _codes[language] ?? language,
        context: context,
        stop: stop.address,
        heard: heard.sendPort,
      ));
      await all;
    } finally {
      heard.close();
      _stop = null;
      calloc.free(stop);
    }
  }

  @override
  void stop() => _stop?.value = 1;
}

typedef _Request = ({
  String library,
  String audio,
  String model,
  String finder,
  String language,
  String context,

  /// The address of a byte that is not 0 once the work should stop.
  int stop,

  /// Gets the arguments of [OnHeard], then null at the end.
  SendPort heard,
});

Future<void> _recognizeApart(_Request request) =>
    Isolate.run(() => _recognize(request));

void _recognize(_Request request) {
  final stop = Pointer<Uint8>.fromAddress(request.stop);
  using((arena) {
    final asr = _Library(DynamicLibrary.open(request.library));
    final error = arena<Uint8>(_errorSize).cast<Utf8>();
    Pointer<T> made<T extends NativeType>(Pointer<T> object) =>
        object == nullptr
        ? throw SpeechRecognizerException(error.toDartString())
        : object;

    final affinity = _Affinity(arena);
    arena.onReleaseAll(affinity.restore);
    final models = made(
      asr.load(
        request.model.toNativeUtf8(allocator: arena),
        request.finder.toNativeUtf8(allocator: arena),
        error,
        _errorSize,
      ),
    );
    arena.onReleaseAll(() => asr.free(models));
    asr.setThreads(models, affinity.useFastCores());
    final speech = made(
      asr.newFile(
        models,
        request.language.toNativeUtf8(allocator: arena),
        0,
        error,
        _errorSize,
      ),
    );
    arena.onReleaseAll(() => asr.freeFile(speech));
    if (request.context.isNotEmpty) {
      asr.setContext(
        speech,
        nullptr,
        request.context.toNativeUtf8(allocator: arena),
        nullptr,
        0,
      );
    }

    void report() {
      final words = <SpokenWord>[];
      while (stop.value == 0) {
        final next = asr.next(speech);
        if (next == nullptr) break;
        words.addAll(wordsFrom(next.toDartString()));
      }
      request.heard.send((words, max(0.0, asr.position(speech))));
    }

    final audio = File(request.audio).openSync();
    arena.onReleaseAll(audio.closeSync);
    final bytes = Uint8List(speechSampleRate * 2);
    final samples = bytes.buffer.asInt16List();
    final chunk = arena<Float>(speechSampleRate);
    final floats = chunk.asTypedList(speechSampleRate);
    while (stop.value == 0) {
      final count = audio.readIntoSync(bytes) ~/ 2;
      if (count == 0) break;
      for (var i = 0; i < count; i++) {
        floats[i] = samples[i] / 32768;
      }
      asr.push(speech, chunk, count);
      report();
    }
    if (stop.value == 0) {
      asr.finish(speech);
      report();
    }
  });
  request.heard.send(null);
}

const _errorSize = 512;

/// The words in [json], a list as TinyASR writes it.
List<SpokenWord> wordsFrom(String json) => [
  for (final word in (jsonDecode(json) as List).cast<Map>())
    SpokenWord(
      word['text'] as String,
      (word['start'] as num).toDouble(),
      (word['end'] as num).toDouble(),
      joined: word['join'] == true,
    ),
];

final class _Models extends Opaque {}

final class _File extends Opaque {}

/// The functions of TinyASR's C interface.
class _Library {
  _Library(DynamicLibrary library)
    : load = library
          .lookupFunction<
            Pointer<_Models> Function(
              Pointer<Utf8>,
              Pointer<Utf8>,
              Pointer<Utf8>,
              Size,
            ),
            Pointer<_Models> Function(
              Pointer<Utf8>,
              Pointer<Utf8>,
              Pointer<Utf8>,
              int,
            )
          >('tinyasr_load_file'),
      setThreads = library
          .lookupFunction<
            Void Function(Pointer<_Models>, Uint32),
            void Function(Pointer<_Models>, int)
          >('tinyasr_set_threads'),
      free = library
          .lookupFunction<
            Void Function(Pointer<_Models>),
            void Function(Pointer<_Models>)
          >('tinyasr_free'),
      newFile = library
          .lookupFunction<
            Pointer<_File> Function(
              Pointer<_Models>,
              Pointer<Utf8>,
              Uint32,
              Pointer<Utf8>,
              Size,
            ),
            Pointer<_File> Function(
              Pointer<_Models>,
              Pointer<Utf8>,
              int,
              Pointer<Utf8>,
              int,
            )
          >('tinyasr_file_new'),
      setContext = library
          .lookupFunction<
            Void Function(
              Pointer<_File>,
              Pointer<Utf8>,
              Pointer<Utf8>,
              Pointer<Utf8>,
              Float,
            ),
            void Function(
              Pointer<_File>,
              Pointer<Utf8>,
              Pointer<Utf8>,
              Pointer<Utf8>,
              double,
            )
          >('tinyasr_file_set_context'),
      push = library
          .lookupFunction<
            Void Function(Pointer<_File>, Pointer<Float>, Size),
            void Function(Pointer<_File>, Pointer<Float>, int)
          >('tinyasr_file_push'),
      next = library
          .lookupFunction<
            Pointer<Utf8> Function(Pointer<_File>),
            Pointer<Utf8> Function(Pointer<_File>)
          >('tinyasr_file_next'),
      position = library
          .lookupFunction<
            Float Function(Pointer<_File>),
            double Function(Pointer<_File>)
          >('tinyasr_file_position'),
      finish = library
          .lookupFunction<
            Void Function(Pointer<_File>),
            void Function(Pointer<_File>)
          >('tinyasr_file_finish'),
      freeFile = library
          .lookupFunction<
            Void Function(Pointer<_File>),
            void Function(Pointer<_File>)
          >('tinyasr_file_free');

  final Pointer<_Models> Function(
    Pointer<Utf8> model,
    Pointer<Utf8> finder,
    Pointer<Utf8> error,
    int errorSize,
  )
  load;
  final void Function(Pointer<_Models>, int threads) setThreads;
  final void Function(Pointer<_Models>) free;
  final Pointer<_File> Function(
    Pointer<_Models>,
    Pointer<Utf8> language,
    int beam,
    Pointer<Utf8> error,
    int errorSize,
  )
  newFile;
  final void Function(
    Pointer<_File>,
    Pointer<Utf8> title,
    Pointer<Utf8> description,
    Pointer<Utf8> caption,
    double score,
  )
  setContext;
  final void Function(Pointer<_File>, Pointer<Float> samples, int count) push;
  final Pointer<Utf8> Function(Pointer<_File>) next;
  final double Function(Pointer<_File>) position;
  final void Function(Pointer<_File>) finish;
  final void Function(Pointer<_File>) freeFile;
}

/// The processor cores the current thread may run on.
class _Affinity {
  _Affinity(Allocator allocator)
    : _before = allocator<Uint64>(_words),
      _fast = allocator<Uint64>(_words) {
    if (!Platform.isAndroid) return;
    _known = _get(0, _words * 8, _before) >= 0;
  }

  static const _words = 16;

  final Pointer<Uint64> _before;
  final Pointer<Uint64> _fast;
  var _known = false;

  static final _get = DynamicLibrary.process()
      .lookupFunction<
        Int Function(Int32, Size, Pointer<Uint64>),
        int Function(int, int, Pointer<Uint64>)
      >('sched_getaffinity');
  static final _set = DynamicLibrary.process()
      .lookupFunction<
        Int Function(Int32, Size, Pointer<Uint64>),
        int Function(int, int, Pointer<Uint64>)
      >('sched_setaffinity');

  /// Keeps the thread on the fastest cores, where the system says which
  /// those are. Returns how many threads to use.
  int useFastCores() {
    final fast = _known ? fastCores(coreCapacities()) : const <int>[];
    if (fast.isEmpty) return max(1, Platform.numberOfProcessors ~/ 2);
    for (final core in fast) {
      _fast[core ~/ 64] |= 1 << (core % 64);
    }
    _set(0, _words * 8, _fast);
    return fast.length;
  }

  void restore() {
    if (_known) _set(0, _words * 8, _before);
  }
}

/// The speed of each processor core as the system rates it, empty when it
/// does not say.
List<int> coreCapacities() {
  final out = <int>[];
  try {
    for (var i = 0; i < Platform.numberOfProcessors; i++) {
      final file = File('/sys/devices/system/cpu/cpu$i/cpu_capacity');
      out.add(int.parse(file.readAsStringSync().trim()));
    }
  } on Exception {
    return const [];
  }
  return out;
}

/// The cores whose speed in [capacities] is within a tenth of the highest.
List<int> fastCores(List<int> capacities) {
  final highest = capacities.fold(0, max);
  return [
    for (final (i, capacity) in capacities.indexed)
      if (highest > 0 && capacity * 10 >= highest * 9) i,
  ];
}
