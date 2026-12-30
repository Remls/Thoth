import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/importing/video_downloader.dart';
import 'package:thoth/importing/ytdlp_updates.dart';
import 'package:thoth/settings/settings.dart';

import 'fake_video_downloader.dart';
import 'settings_test.dart' show MemorySecretStore;

class _FailingDownloader extends FakeVideoDownloader {
  int tries = 0;

  @override
  Future<String?> update() async {
    tries++;
    throw const DownloadFailure('Network error');
  }
}

void main() {
  late Settings settings;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load(
      await SharedPreferences.getInstance(),
      MemorySecretStore(),
    );
    now = DateTime(2026, 3, 1, 9);
  });

  YtdlpUpdater updater(VideoDownloader downloader) =>
      YtdlpUpdater(settings: settings, downloader: downloader, now: () => now);

  test('updates once a day', () async {
    final downloader = FakeVideoDownloader(latest: '2026.02.01');
    final ytdlp = updater(downloader);

    await ytdlp.updateIfDue();
    expect(downloader.installed, '2026.02.01');
    expect(settings.ytdlpChecked, now);

    downloader.latest = '2026.02.15';
    now = now.add(const Duration(hours: 23));
    await ytdlp.updateIfDue();
    expect(downloader.installed, '2026.02.01');

    now = now.add(const Duration(hours: 1));
    await ytdlp.updateIfDue();
    expect(downloader.installed, '2026.02.15');
  });

  test('waits while yt-dlp is in use', () async {
    final downloader = FakeVideoDownloader(latest: '2026.02.01')..busy = true;
    await updater(downloader).updateIfDue();
    expect(downloader.installed, '2026.01.01');
    expect(settings.ytdlpChecked, isNull);
  });

  test('tries again after a failure', () async {
    final downloader = _FailingDownloader();
    final ytdlp = updater(downloader);
    await ytdlp.updateIfDue();
    await ytdlp.updateIfDue();
    expect(downloader.tries, 2);
    expect(settings.ytdlpChecked, isNull);
  });
}
