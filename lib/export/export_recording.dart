import 'dart:io';

import 'package:path/path.dart' as p;

import '../editing/trim.dart';
import '../library/library.dart';
import '../media/media_tools.dart';

/// A voice-over in [lang] as the sound, with the recording's own quietly under
/// it when [underneath].
typedef VoiceTrack = ({String lang, bool underneath});

/// The sound of [recording] with [voice], cut to [clip]. When both sounds play,
/// they are mixed into [dir]. [onProgress] runs from 0 to 1.
Future<SoundPart> voicedSound(
  Library library,
  MediaTools media,
  File recording,
  VoiceTrack? voice,
  Clip? clip,
  Directory dir, {
  required double seconds,
  void Function(double done)? onProgress,
}) async {
  if (voice == null) return (file: recording, clip: clip);
  final file = library.voiceOverFile(recording, voice.lang);
  if (!voice.underneath) return (file: file, clip: clip);
  final mix = File(p.join(dir.path, 'sound.m4a'));
  await media.addVoiceOver(
    recording,
    file,
    mix,
    picture: false,
    underneath: true,
    clip: clip,
    onTime: seconds <= 0
        ? null
        : (at) => onProgress?.call((at / seconds).clamp(0.0, 1.0)),
  );
  return (file: mix, clip: null);
}

/// Writes [recording] with [voice] as its sound, cut to [trim], into [dir].
/// [onProgress] runs from 0 to 1.
Future<File> exportRecording(
  Library library,
  MediaTools media,
  Recording recording,
  Directory dir, {
  VoiceTrack? voice,
  TrimRange? trim,
  void Function(double done)? onProgress,
}) async {
  final file = recording.file;
  final picture = recording.isVideo;
  final clip = trim?.clip;
  final seconds = clip?.length ?? await media.duration(file) ?? 0;
  File output(String extension) =>
      File(p.join(dir.path, '${recording.name}$extension'));
  if (voice != null && picture && clip == null) {
    final out = output(pictureCopyExtension(file));
    await media.addVoiceOver(
      file,
      library.voiceOverFile(file, voice.lang),
      out,
      picture: true,
      underneath: voice.underneath,
      onTime: seconds <= 0
          ? null
          : (at) => onProgress?.call((at / seconds).clamp(0.0, 1.0)),
    );
    return out;
  }
  final mixing = voice != null && voice.underneath;
  final half = mixing && picture;
  final work = dir.createTempSync('sound');
  try {
    final sound = await voicedSound(
      library,
      media,
      file,
      voice,
      clip,
      work,
      seconds: seconds,
      onProgress: (done) => onProgress?.call(half ? done / 2 : done),
    );
    if (!picture && sound.clip == null) {
      return await sound.file.copy(output(p.extension(sound.file.path)).path);
    }
    final out = output(
      trimmedExtension(picture ? file : sound.file, picture: picture),
    );
    await media.trim(
      picture ? file : sound.file,
      out,
      clip: clip!,
      picture: picture,
      sound: picture && voice != null ? sound : null,
      onProgress: (done) => onProgress?.call(half ? 0.5 + done / 2 : done),
      onRetry: () => onProgress?.call(half ? 0.5 : 0),
    );
    return out;
  } finally {
    work.deleteSync(recursive: true);
  }
}
