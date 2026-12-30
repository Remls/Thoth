import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/importing/video_downloader.dart';

void main() {
  test('reads the reason from the last error line', () {
    expect(
      downloaderError(
        'WARNING: [youtube] slow\n'
        'ERROR: [youtube] abc123: Video unavailable\n',
      ),
      'Video unavailable',
    );
    expect(
      downloaderError('ERROR: [generic] Unsupported URL: https://a.test/x'),
      'Unsupported URL: https://a.test/x',
    );
  });

  test('falls back to the last line, or a plain message', () {
    expect(downloaderError('one\ntwo\n'), 'two');
    expect(downloaderError('  \n'), 'The download failed');
  });

  test('downloaderStage keeps what yt-dlp says it is doing', () {
    expect(
      downloaderStage('[site] Abc-123_x: Downloading webpage'),
      'Downloading webpage',
    );
    expect(
      downloaderStage(
        '[site] [jsc:quickjs] Solving JS challenges using quickjs',
      ),
      'Solving JS challenges using quickjs',
    );
    expect(
      downloaderStage('[site] Extracting URL: https://example.com/v?x=1'),
      'Extracting URL',
    );
    expect(downloaderStage('[site] Setting up session'), 'Setting up session');
    expect(
      downloaderStage('[info] Abc: Downloading 1 format(s): 18'),
      'Downloading 1 format(s): 18',
    );
    expect(
      downloaderStage('[Merger] Merging formats into "/data/x/video.mp4"'),
      'Merging formats into',
    );
    expect(
      downloaderStage('[info] Abc: Downloading 1 time ranges: 60.0-80.0'),
      'Downloading the part',
    );
    expect(downloaderStage("[info] Writing '%()j' to: /data/x.json"), isNull);
    expect(downloaderStage('   '), isNull);
  });
}
