import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../library/library.dart';
import '../media/media_tools.dart';
import '../playback/playback.dart';
import '../playback/playback_source.dart';
import '../settings/settings.dart';

/// Which sound the open recording plays with, and the copies made to play a
/// voice-over.
class RecordingAudio extends ChangeNotifier {
  RecordingAudio({
    required this._library,
    required this._media,
    required this._settings,
    required this._player,
    required this._openRecording,
    required this._sourceOf,
    required this._load,
  });

  final Library _library;
  final MediaTools _media;
  final Settings _settings;
  final Playback _player;

  /// The open recording once it can be played, else null.
  final Recording? Function() _openRecording;

  /// The file to play for a recording's own sound.
  final Future<PlaybackSource> Function(Recording recording) _sourceOf;

  /// Loads a file of a recording into the player at a position.
  final Future<void> Function(Recording recording, File file, Duration position)
  _load;

  /// The voice-over playing, or null for the recording's own sound.
  String? lang;

  /// The copy being played with a voice-over added, if any.
  File? copy;

  /// Whether a copy with the chosen voice-over is being made.
  bool makingCopy = false;

  /// From 0 to 1, when known.
  final progress = ValueNotifier<double?>(null);

  /// Whether the player is moving to another sound of the same recording.
  bool switching = false;

  /// The voice-over last chosen, while it is prepared.
  ({String? lang, MediaTools tools})? _next;

  /// Whether the chosen voice-over is being prepared, while the player carries
  /// on with the sound it has.
  bool get preparing => _next != null;

  /// The voice-over chosen, playing or not yet, or null for the recording's
  /// own sound.
  String? get chosen => _next == null ? lang : _next!.lang;

  /// Goes back to the recording's own sound without telling listeners.
  void reset() {
    _next?.tools.cancel();
    _next = null;
    makingCopy = false;
    lang = null;
    copy = null;
  }

  /// Plays the voice-over in [lang], or the recording's own sound when null,
  /// from where it is. A copy with the voice-over added is made the first time
  /// it is needed. Throws a [MediaException] or a [PlaybackException] when that
  /// fails.
  Future<void> play(String? lang) async {
    final r = _openRecording();
    if (r == null) return;
    _next?.tools.cancel();
    makingCopy = false;
    if (lang == null && this.lang == null) {
      _next = null;
      return notifyListeners();
    }
    final tools = _media.fresh();
    final next = _next = (lang: lang, tools: tools);
    bool isCurrent() => identical(_next, next);
    progress.value = null;
    notifyListeners();
    File? made;
    File? partial;
    try {
      final source = await _sourceOf(r);
      if (!isCurrent()) return;
      final picture = r.isVideo && !source.pictureUnavailable;
      final underneath = _settings.originalUnderneath;
      var file = source.file;
      if (lang != null) {
        file = _library.voiceOverFile(r.file, lang);
        if (picture || underneath) {
          final ext = picture ? pictureCopyExtension(source.file) : '.m4a';
          final dir = _library.sidecarDir(r.file).path;
          final name =
              '.listen.$lang.${_stamp(file)}'
              '${underneath ? '.under' : ''}.tmp$ext';
          made = File(p.join(dir, name));
          if (!made.existsSync()) {
            final now = DateTime.now().microsecondsSinceEpoch;
            partial = File(p.join(dir, '.partial-$now$name'));
            makingCopy = true;
            notifyListeners();
            final length = (_player.duration?.inMilliseconds ?? 0) / 1000;
            await tools.addVoiceOver(
              source.file,
              file,
              partial,
              picture: picture,
              underneath: underneath,
              onTime: length <= 0
                  ? null
                  : (seconds) {
                      if (isCurrent()) {
                        progress.value = (seconds / length).clamp(0, 1);
                      }
                    },
            );
            if (!isCurrent()) return;
            partial.renameSync(made.path);
          }
          file = made;
        }
      }
      if (!isCurrent()) return;
      await _switchTo(r, file);
      if (!isCurrent()) return;
      this.lang = lang;
      copy = made;
      deleteOldCopies(r.file);
    } on PlaybackException {
      if (made != null && made.existsSync()) made.deleteSync();
      if (!isCurrent()) return;
      this.lang = null;
      copy = null;
      await _switchTo(r, (await _sourceOf(r)).file);
      rethrow;
    } on MediaException {
      if (isCurrent()) rethrow;
    } finally {
      if (partial != null && partial.existsSync()) partial.deleteSync();
      if (isCurrent()) {
        _next = null;
        makingCopy = false;
        notifyListeners();
      }
    }
  }

  /// Loads [file] in place of what the player has, keeping its position and
  /// whether it plays.
  Future<void> _switchTo(Recording r, File file) async {
    final playing = _player.playing;
    switching = true;
    try {
      await _load(r, file, _player.position);
    } finally {
      switching = false;
    }
    if (playing && _openRecording()?.relPath == r.relPath) {
      unawaited(_player.play());
    }
  }

  /// The language, the voice-over's [_stamp], and whether the original plays
  /// underneath.
  static final _copyName = RegExp(
    r'^\.listen\.(\w+)\.(\d+-\d+)(\.under)?\.tmp\.\w+$',
  );

  /// Tells one version of [voiceOver] from another.
  static String _stamp(File voiceOver) {
    final stat = voiceOver.statSync();
    return '${stat.modified.millisecondsSinceEpoch}-${stat.size}';
  }

  /// Deletes the copies made with a voice-over that has been replaced or
  /// deleted, except the one being played.
  void deleteOldCopies(File recording) {
    final dir = _library.sidecarDir(recording);
    if (!dir.existsSync()) return;
    for (final file in dir.listSync()) {
      final name = _copyName.firstMatch(p.basename(file.path));
      if (name == null || file.path == copy?.path) continue;
      final voiceOver = _library.voiceOverFile(recording, name[1]!);
      if (!voiceOver.existsSync() || _stamp(voiceOver) != name[2]) {
        file.deleteSync();
      }
    }
  }

  @override
  void dispose() {
    progress.dispose();
    super.dispose();
  }
}
