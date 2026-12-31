import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'export/video_export.dart';
import 'importing/import_steps.dart';
import 'importing/ytdlp_updates.dart';
import 'jobs/job_keeper.dart';
import 'jobs/notification_taps.dart';
import 'on_screen_text/on_screen_text_sheet.dart';
import 'settings/settings_screen.dart';
import 'languages/font_store.dart';
import 'library/library.dart';
import 'library/library_screen.dart';
import 'library/recording_meta.dart';
import 'media/media_tools.dart';
import 'playback/artwork.dart';
import 'playback/media_session.dart';
import 'playback/pip.dart';
import 'playback/playback.dart';
import 'playback/video_playback.dart';
import 'session.dart';
import 'settings/about_screen.dart';
import 'settings/settings.dart';
import 'settings/updates.dart';
import 'transcription/local_models.dart';
import 'ui/notice.dart';
import 'ui/theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(_fontLicenses);
  LicenseRegistry.addLicense(_modelLicenses);
  final handler = await AudioService.init(
    builder: PlaybackHandler.new,
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'io.remls.thoth.playback',
      androidNotificationChannelName: 'Playback',
      androidNotificationOngoing: true,
      androidNotificationIcon: 'drawable/ic_stat_thoth',
      fastForwardInterval: skipInterval,
      rewindInterval: skipInterval,
    ),
  );
  final base = await getApplicationDocumentsDirectory();
  final library = Library(Directory(p.join(base.path, 'audios')));
  migrateSidecars(library.root.path);
  final prefs = await SharedPreferences.getInstance();
  final settings = await Settings.load(prefs, const KeystoreSecretStore());
  final session = Session(
    library,
    prefs,
    settings,
    FfmpegMediaTools(),
    fonts: FontStore(
      dir: Directory(
        p.join((await getApplicationSupportDirectory()).path, 'fonts'),
      ),
    ),
    localModels: LocalModelStore(
      dir: Directory(
        p.join((await getApplicationSupportDirectory()).path, 'tinyasr'),
      ),
    ),
    player: MediaSessionPlayback(
      audioPlayback: JustAudioPlayback(),
      videoPlayback: VideoPlayback(),
      handler: handler,
      isVideo: (file) =>
          videoExts.contains(p.extension(file.path).toLowerCase()),
      artwork: Artwork(
        Directory(p.join((await getApplicationCacheDirectory()).path, 'art')),
        const PlatformArtworkSource(),
      ).of,
    ),
  );
  void fetchFonts() => session.fonts.fetch(fontsOf(session.languages.all));
  session.languages.addListener(fetchFonts);
  fetchFonts();
  const updater = UpdateInstaller();
  appUpdates = UpdateWatcher(
    settings: settings,
    installed: await installedVersion,
    fetch: () async {
      final client = http.Client();
      try {
        return await latestRelease(client);
      } finally {
        client.close();
      }
    },
    announce: (release) => updater.notify(
      'Thoth ${release.version} is available',
      "Tap to see what's new",
    ),
  );
  Future<void> chooseDetected(String relPath) async {
    await openRecording?.call(relPath);
    final open = session.recording;
    final context = appNavigator.currentContext;
    if (open?.relPath != relPath || context == null || !context.mounted) return;
    await chooseText(
      context,
      session,
      open!,
      onSettings: () => appNavigator.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => SettingsScreen(session: session),
        ),
      ),
    );
  }

  JobKeeper(
    const AndroidBackgroundKeeper(),
    isOnScreen: () => appOnScreen,
    showMessage: (heading, detail, open) => showNotice(
      heading,
      detail: detail,
      action: switch (open) {
        null => null,
        _ when open.startsWith(detectedTap) => (
          label: 'Choose',
          onPressed: () => chooseDetected(open.substring(detectedTap.length)),
        ),
        _ => (
          label: 'View',
          onPressed: () =>
              openRecording?.call(open.substring(recordingTap.length)),
        ),
      },
    ),
    stepOf: (kind, target) {
      final run = session.imports.of(target);
      return switch (run?.runningOf(detecting: kind == .screenText)) {
        final at? => stepName(run!, at),
        null => null,
      };
    },
  ).attach(session);
  session.onImportStepFailed = (run, index) => showFailure(
    stepFailed(run, index),
    detail: '${run.name}: ${run.errorAt(index)}',
    action: (
      label: 'Retry',
      onPressed: () => session.imports.retry(run, index),
    ),
  );
  runApp(
    ThothApp(session: session, pip: PipController(const AndroidPipWindow())),
  );
  void openAbout() => appNavigator.currentState?.push(
    MaterialPageRoute<void>(builder: (_) => AboutScreen(session: session)),
  );
  Future<void> openTapped() async {
    final tapped = await takeNotificationTap();
    if (tapped == aboutTap) {
      openAbout();
    } else if (tapped != null && tapped.startsWith(recordingTap)) {
      await openRecording?.call(tapped.substring(recordingTap.length));
    } else if (tapped != null && tapped.startsWith(detectedTap)) {
      await chooseDetected(tapped.substring(detectedTap.length));
    } else if (tapped != null && tapped.startsWith(installTap)) {
      final apk = downloadedUpdate(
        await getTemporaryDirectory(),
        tapped.substring(installTap.length),
      );
      if (apk == null) {
        openAbout();
      } else {
        await updater.install(apk);
      }
    }
  }

  final ytdlp = YtdlpUpdater(
    settings: settings,
    downloader: session.downloader,
  );
  Future<void> resumed() async {
    fetchFonts();
    unawaited(ytdlp.updateIfDue());
    try {
      await openTapped();
    } finally {
      showDueVideos();
    }
    await appUpdates.checkIfDue();
  }

  listenForNotificationTaps(openTapped);
  AppLifecycleListener(onResume: resumed);
  WidgetsBinding.instance.addPostFrameCallback((_) => resumed());
}

class ThothApp extends StatelessWidget {
  const ThothApp({super.key, required this.session, required this.pip});

  final Session session;
  final PipController pip;

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (wallpaperLight, wallpaperDark) {
        wallpaperColorsAvailable = wallpaperLight != null;
        return ListenableBuilder(
          listenable: Listenable.merge([session.settings, session.languages]),
          builder: (context, _) {
            fallbackFonts = fontsOf(session.languages.all);
            final wallpaper = session.settings.wallpaperColors;
            return MaterialApp(
              title: 'Thoth',
              theme: appTheme(
                (wallpaper ? wallpaperLight : null) ?? appColorScheme(.light),
              ),
              darkTheme: appTheme(
                (wallpaper ? wallpaperDark : null) ?? appColorScheme(.dark),
              ),
              themeMode: session.settings.themeMode,
              navigatorKey: appNavigator,
              builder: (context, child) => ListenableBuilder(
                listenable: pip,
                builder: (context, _) => NoticeHost(
                  notices: appNotices,
                  hidden: pip.inPip,
                  child: child!,
                ),
              ),
              navigatorObservers: [pipRouteObserver],
              home: LibraryScreen(session: session, pip: pip),
            );
          },
        );
      },
    );
  }
}

Stream<LicenseEntry> _modelLicenses() async* {
  for (final name in ['TinyASR', 'Silero VAD', 'PP-OCRv5', 'ncnn']) {
    yield LicenseEntryWithLineBreaks([
      name,
    ], await rootBundle.loadString('assets/licenses/$name.txt'));
  }
}

Stream<LicenseEntry> _fontLicenses() async* {
  for (final (family, file) in [
    ('Bricolage Grotesque', 'BricolageGrotesque'),
    ('Instrument Sans', 'InstrumentSans'),
    ('Noto Sans', 'NotoSans'),
  ]) {
    yield LicenseEntryWithLineBreaks([
      family,
    ], await rootBundle.loadString('assets/fonts/$file-OFL.txt'));
  }
}
