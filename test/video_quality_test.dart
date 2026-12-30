import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/importing/video_downloader.dart';
import 'package:thoth/importing/video_quality.dart';

const _mb = 1024 * 1024;

VideoFormat _picture(int lines, String codec, int mb, {num? fps}) =>
    VideoFormat(
      ext: 'mp4',
      lines: lines,
      videoCodec: codec,
      audioCodec: 'none',
      fps: fps,
      bytes: mb * _mb,
    );

VideoFormat _sound(String codec, int channels, int mb, {String ext = 'm4a'}) =>
    VideoFormat(
      ext: ext,
      videoCodec: 'none',
      audioCodec: codec,
      channels: channels,
      bytes: mb * _mb,
    );

VideoInfo _info(List<VideoFormat> formats) => (
  title: null,
  description: null,
  duration: const Duration(minutes: 10),
  ext: 'mp4',
  site: null,
  formats: formats,
  saved: null,
);

void main() {
  final split = _info([
    _sound('opus', 2, 9, ext: 'webm'),
    _sound('mp4a.40.2', 6, 30),
    _sound('mp4a.40.2', 2, 10),
    _picture(360, 'avc1', 20),
    _picture(480, 'av01', 25),
    _picture(480, 'avc1', 32),
    _picture(1080, 'avc1', 280, fps: 60),
    _picture(2160, 'av01', 700, fps: 60),
  ]);

  test('picks the picture and stereo sound for each quality', () {
    int? mb(QualityChoice choice) => pickVideo(split, choice).bytes! ~/ _mb;
    expect(mb(.sound), 10);
    expect(mb(.p480), 42);
    expect(mb(.p1080), 290);
    expect(mb(.highest), 730);
    expect(pickVideo(split, .highest).lines, 2160);
    expect(pickVideo(split, .sound).soundExt, 'm4a');
    expect(
      pickVideo(split, .p480, (
        start: null,
        end: const Duration(minutes: 5),
      )).bytes,
      21 * _mb,
    );
  });

  test('takes the nearest picture when the site lacks the one asked for', () {
    expect(pickVideo(_info([_picture(720, 'avc1', 9)]), .p480).lines, 720);
    expect(pickVideo(_info([_picture(360, 'avc1', 9)]), .p1080).lines, 360);
  });

  test('a file with its own sound needs no other', () {
    final info = _info([
      const VideoFormat(lines: 720, bytes: 5 * _mb),
      _sound('mp4a', 2, 3),
    ]);
    expect(pickVideo(info, .p1080).bytes, 5 * _mb);
  });

  test('automatic is 1080p under the limit, else 480p', () {
    QualityChoice at(int limit, [VideoInfo? info]) =>
        settleQuality((choice: .automatic, limitMb: limit), info);
    expect(at(200, split), QualityChoice.p480);
    expect(at(500, split), QualityChoice.p1080);
    expect(at(500), QualityChoice.p480);
    expect(
      at(500, _info([const VideoFormat(lines: 1080)])),
      QualityChoice.p480,
    );
    expect(
      settleQuality(defaultQuality, split, (
        start: null,
        end: const Duration(minutes: 1),
      )),
      QualityChoice.p1080,
    );
  });

  test('the label says what the quality makes of the video', () {
    String label(QualityChoice choice, [VideoInfo? info]) =>
        qualityLabel((choice: choice, limitMb: 100), info, null);
    expect(label(.automatic), 'Automatic');
    expect(label(.automatic, split), 'Automatic: 480p, about 42.0 MB');
    expect(label(.p1080, split), '1080p, about 290 MB');
    expect(label(.highest, split), 'Highest: 2160p, about 730 MB');
    expect(label(.sound, split), 'Sound only, about 10.0 MB');
    expect(label(.automatic, _info([])), 'Automatic: 480p');
    expect(label(.p1080, _info([])), '1080p');
    expect(choiceDetail(split, .p480, null), 'about 42.0 MB');
    expect(choiceDetail(split, .highest, null), '2160p, about 730 MB');
  });

  test('a quality is read back, and junk reads as the default', () {
    const sound = (choice: QualityChoice.sound, limitMb: 25);
    expect(readQuality(qualityJson(sound)), sound);
    expect(readQuality(null), defaultQuality);
    expect(readQuality({'choice': 'x', 'limitMb': -1}), defaultQuality);
  });
}
