import 'dart:math';

import '../export/video_part.dart';
import '../ui/progress_text.dart';
import 'video_downloader.dart';

/// What to download of a video.
enum QualityChoice {
  automatic('Automatic'),
  sound('Sound only'),
  p480('480p'),
  p1080('1080p'),
  highest('Highest');

  const QualityChoice(this.label);

  final String label;
}

/// The quality chosen for a download. Automatic is 1080p when that is under
/// [limitMb] megabytes, else 480p.
typedef VideoQuality = ({QualityChoice choice, int limitMb});

const defaultQuality = (choice: QualityChoice.automatic, limitMb: 100);

/// The limits offered for the automatic quality, in megabytes.
const qualityLimits = [25, 50, 100, 200, 500];

/// The quality saved as [json]. What cannot be read is the default.
VideoQuality readQuality(Object? json) {
  if (json is! Map) return defaultQuality;
  final limit = json['limitMb'];
  return (
    choice:
        QualityChoice.values.asNameMap()[json['choice']] ??
        defaultQuality.choice,
    limitMb: limit is int && limit > 0 ? limit : defaultQuality.limitMb,
  );
}

Map<String, Object> qualityJson(VideoQuality quality) => {
  'choice': quality.choice.name,
  'limitMb': quality.limitMb,
};

/// One of the files a site has of a video. A codec is "none" when the file
/// has no picture or no sound, and null when the site does not say.
class VideoFormat {
  const VideoFormat({
    this.ext,
    this.lines,
    this.videoCodec,
    this.audioCodec,
    this.fps,
    this.channels,
    this.language,
    this.rank,
    this.bytes,
  });

  factory VideoFormat.fromMap(Map<Object?, Object?> map) {
    final width = map['width'] as num?;
    final height = map['height'] as num?;
    return VideoFormat(
      ext: map['ext'] as String?,
      lines: width == null || height == null
          ? height?.toInt()
          : min(width, height).toInt(),
      videoCodec: map['vcodec'] as String?,
      audioCodec: map['acodec'] as String?,
      fps: map['fps'] as num?,
      channels: map['channels'] as num?,
      language: map['language'] as num?,
      rank: map['rank'] as num?,
      bytes: (map['bytes'] as num?)?.toInt(),
    );
  }

  final String? ext;

  /// The picture's shorter side, in pixels.
  final int? lines;
  final String? videoCodec;
  final String? audioCodec;
  final num? fps;
  final num? channels;

  /// How well the sound's language suits, and how good the site says the
  /// file is. Higher is better.
  final num? language;
  final num? rank;
  final int? bytes;

  bool get hasPicture => videoCodec != 'none';
  bool get hasSound => audioCodec != 'none';
}

const _sorts = {
  QualityChoice.sound: 'res:480,acodec:aac,channels:2',
  QualityChoice.p480: 'res:480,vcodec:h264,acodec:aac,channels:2',
  QualityChoice.p1080: 'res:1080,vcodec:h264,acodec:aac,channels:2',
};

/// The options that make yt-dlp download [choice].
List<String> qualityOptions(QualityChoice choice) => [
  if (choice == .sound) ...['-f', 'ba/b', '-x'],
  if (_sorts[choice] case final sort?) ...['-S', sort],
];

final _videoCodecs = [
  RegExp('theora'),
  RegExp('mp4v|h263'),
  RegExp('vp0?8'),
  RegExp('[hx]264|avc'),
  RegExp('[hx]265|he?vc?'),
  RegExp('vp0?9'),
  RegExp('av0?1'),
];
final _audioCodecs = [
  RegExp('dts'),
  RegExp(r'^ac-?3'),
  RegExp('e-?a?c-?3'),
  RegExp('ac-?4'),
  RegExp('mp3'),
  RegExp('mp?4a?|aac'),
  RegExp('vorbis|ogg'),
  RegExp('opus'),
  RegExp('wav|flac|alac'),
];

/// Where [codec] comes in [order], from 1, or 0 when it is not in it.
int _codecRank(List<RegExp> order, String? codec) => codec == null
    ? 0
    : order.indexWhere((c) => c.hasMatch(codec.toLowerCase())) + 1;

/// [value] as a rank where the best is the highest up to [limit], then the
/// lowest above it.
num _upTo(num limit, num? value) => switch (value) {
  null => double.negativeInfinity,
  final v when v > limit => -v,
  final v => v,
};

/// The ranks yt-dlp compares [format] by for [choice], most telling first.
List<num> _ranks(VideoFormat format, QualityChoice choice) {
  final video = _codecRank(_videoCodecs, format.videoCodec);
  final audio = _codecRank(_audioCodecs, format.audioCodec);
  final cap = switch (choice) {
    .highest => null,
    .p1080 => 1080,
    _ => 480,
  };
  return [
    if (cap != null) ...[
      _upTo(cap, format.lines),
      if (choice != .sound) _upTo(4, video),
      _upTo(6, audio),
      _upTo(2, format.channels),
    ],
    format.language ?? -1,
    format.rank ?? -1,
    format.lines ?? -1,
    format.fps ?? -1,
    video,
    format.channels ?? -1,
    audio,
    format.bytes ?? -1,
  ];
}

VideoFormat? _best(Iterable<VideoFormat> formats, QualityChoice choice) {
  VideoFormat? best;
  List<num>? ranks;
  for (final format in formats) {
    final its = _ranks(format, choice);
    var order = 0;
    for (var i = 0; ranks != null && i < its.length && order == 0; i++) {
      order = its[i].compareTo(ranks[i]);
    }
    if (ranks == null || order > 0) (best, ranks) = (format, its);
  }
  return best;
}

/// What a download makes: the picture's shorter side, about how many bytes,
/// and the extension of the sound when it is only sound. Each is null when
/// not known.
typedef PickedVideo = ({int? lines, int? bytes, String? soundExt});

/// What yt-dlp downloads of the video [info] describes for [choice], which
/// is not automatic. [part] narrows the bytes to that part.
PickedVideo pickVideo(VideoInfo info, QualityChoice choice, [VideoPart? part]) {
  final sound = _best(
    info.formats.where((f) => f.hasSound && !f.hasPicture),
    choice,
  );
  final onlySound = choice == .sound;
  final main = onlySound
      ? sound
      : _best(info.formats.where((f) => f.hasPicture), choice) ?? sound;
  int? bytes = main?.bytes;
  if (main != null && !main.hasSound && sound != null) {
    bytes = bytes == null || sound.bytes == null ? null : bytes + sound.bytes!;
  }
  if (part != null && bytes != null) {
    final length = info.duration;
    bytes = length == null ? null : bytesOfPart(bytes, part, length);
  }
  return (
    lines: onlySound ? null : main?.lines,
    bytes: bytes,
    soundExt: !onlySound || main == null
        ? null
        : _codecRank(_audioCodecs, main.audioCodec) == 8
        ? 'opus'
        : main.ext,
  );
}

/// The quality to download [part] of the video [info] describes in, with
/// automatic settled.
QualityChoice settleQuality(
  VideoQuality quality,
  VideoInfo? info, [
  VideoPart? part,
]) {
  if (quality.choice != .automatic) return quality.choice;
  final bytes = info == null ? null : pickVideo(info, .p1080, part).bytes;
  return bytes != null && bytes < quality.limitMb * 1024 * 1024
      ? .p1080
      : .p480;
}

/// The picture and size [choice] makes, as text, or null when neither is
/// known.
String? _detail(VideoInfo info, QualityChoice choice, VideoPart? part) {
  final (:lines, :bytes, soundExt: _) = pickVideo(info, choice, part);
  final parts = [
    if (lines != null) '${lines}p',
    if (bytes != null) 'about ${formatBytes(bytes)}',
  ];
  return parts.isEmpty ? null : parts.join(', ');
}

/// What downloading [choice] makes, to show beside its name.
String? choiceDetail(VideoInfo info, QualityChoice choice, VideoPart? part) {
  final detail = _detail(info, choice, part);
  final own = '${choice.label}, ';
  return detail != null && detail.startsWith(own)
      ? detail.substring(own.length)
      : detail == choice.label
      ? null
      : detail;
}

/// [quality] as the import sheet shows it, with what it makes of the video
/// [info] describes once that is read.
String qualityLabel(VideoQuality quality, VideoInfo? info, VideoPart? part) {
  final name = quality.choice.label;
  if (info == null) return name;
  final settled = settleQuality(quality, info, part);
  if (settled != quality.choice) {
    return '$name: ${_detail(info, settled, part) ?? settled.label}';
  }
  final detail = _detail(info, settled, part);
  if (detail == null || detail == name) return name;
  if (detail.startsWith('$name, ')) return detail;
  return detail.startsWith('about') ? '$name, $detail' : '$name: $detail';
}
