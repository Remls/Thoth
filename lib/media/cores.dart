import 'dart:ffi';
import 'dart:io';
import 'dart:math';

/// The processor cores the current thread may run on.
class CoreAffinity {
  CoreAffinity(Allocator allocator)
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

  /// Keeps the thread on the [fastCores], where the system says which those
  /// are. Returns how many threads to use.
  int useFastCores({double share = 0.9}) {
    final fast = _known
        ? fastCores(coreCapacities(), share: share)
        : const <int>[];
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

/// The speed of each core as the system rates it, empty when it does not say.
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

/// The cores with at least [share] of the highest speed in [capacities].
List<int> fastCores(List<int> capacities, {double share = 0.9}) {
  final highest = capacities.fold(0, max);
  return [
    for (final (i, capacity) in capacities.indexed)
      if (highest > 0 && capacity >= highest * share) i,
  ];
}
