import 'package:flutter_test/flutter_test.dart';
import 'package:thoth/video_downloader.dart';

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
}
