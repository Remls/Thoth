import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../library/library.dart';
import '../media/media_tools.dart';

const _prefsKey = 'durations';

/// How many files are measured at once.
const _workers = 4;

/// How many new lengths are found before listeners hear of them.
const _showEvery = 10;

/// How many new lengths are found before they are saved.
const _saveEvery = 20;

/// Recording lengths, probed once per file and remembered across launches.
/// An entry is reused while the file's size and modification time match.
class DurationCache extends ChangeNotifier {
  DurationCache(this._prefs, this._media) {
    final stored = _prefs.getString(_prefsKey);
    if (stored == null) return;
    try {
      final decoded = jsonDecode(stored) as Map<String, dynamic>;
      for (final MapEntry(:key, :value) in decoded.entries) {
        _entries[key] = (value as List).cast<num>();
      }
    } on FormatException {
      // Starts empty.
    }
  }

  final SharedPreferences _prefs;
  final MediaTools _media;

  /// Size in bytes, modification time in milliseconds and length in seconds,
  /// keyed by the recording's path relative to the library root.
  final _entries = <String, List<num>>{};
  bool _probing = false;

  /// Recordings passed to [probe] while it ran, the latest only.
  List<Recording>? _waiting;

  /// The cached length of [recording] in seconds, if it is still valid.
  double? of(Recording recording) {
    final entry = _entries[recording.relPath];
    if (entry == null) return null;
    final stat = recording.file.statSync();
    if (entry[0] != stat.size ||
        entry[1] != stat.modified.millisecondsSinceEpoch) {
      return null;
    }
    return entry[2].toDouble();
  }

  /// The length of [recording] in seconds, measured when it is not cached,
  /// or null when it cannot be read.
  Future<double?> measure(Recording recording) async =>
      of(recording) ?? await _media.duration(recording.file);

  /// Measures the recordings that have no valid entry, a few at a time,
  /// saving and telling listeners as it goes. Recordings passed while it
  /// runs are measured once it is done.
  Future<void> probe(Iterable<Recording> recordings) async {
    if (_probing) {
      _waiting = recordings.toList();
      return;
    }
    _probing = true;
    try {
      List<Recording>? batch = recordings.toList();
      while (batch != null) {
        await _probeAll(batch);
        batch = _waiting;
        _waiting = null;
      }
    } finally {
      _probing = false;
    }
  }

  Future<void> _probeAll(List<Recording> recordings) async {
    final todo = [
      for (final r in recordings)
        if (r.file.existsSync() && of(r) == null) r,
    ].iterator;
    var unsaved = 0;
    var unshown = 0;
    Future<void> worker() async {
      while (todo.moveNext()) {
        final recording = todo.current;
        final seconds = await _media.duration(recording.file);
        if (seconds == null || !recording.file.existsSync()) continue;
        final stat = recording.file.statSync();
        _entries[recording.relPath] = [
          stat.size,
          stat.modified.millisecondsSinceEpoch,
          seconds,
        ];
        if (++unshown >= _showEvery) {
          unshown = 0;
          notifyListeners();
        }
        if (++unsaved >= _saveEvery) {
          unsaved = 0;
          await _save();
        }
      }
    }

    await Future.wait([for (var i = 0; i < _workers; i++) worker()]);
    if (unshown > 0) notifyListeners();
    if (unsaved > 0) await _save();
  }

  Future<void> _save() => _prefs.setString(_prefsKey, jsonEncode(_entries));
}
