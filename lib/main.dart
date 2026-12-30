import 'dart:async';

import 'dart:io';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:audio_service/audio_service.dart';
import 'package:material_ui/material_ui.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'artwork.dart';
import 'import_steps.dart';
import 'library_screen.dart';
import 'font_store.dart';
import 'job_keeper.dart';
import 'library.dart';
import 'local_models.dart';
import 'media_session.dart';
import 'media_tools.dart';
import 'notice.dart';
import 'notification_taps.dart';
import 'pip.dart';
import 'playback.dart';
import 'recording_meta.dart';
import 'session.dart';
import 'settings.dart';
import 'settings_screen.dart';
import 'theme.dart';
import 'updates.dart';
import 'video_export.dart';
import 'video_playback.dart';
import 'ytdlp_updates.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(_fontLicenses);
  LicenseRegistry.addLicense(_speechLicenses);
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
  const updater = AndroidUpdateInstaller();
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
  JobKeeper(
    const AndroidBackgroundKeeper(),
    isOnScreen: () => appOnScreen,
    showMessage: (heading, detail, recording) => showNotice(
      heading,
      detail: detail,
      action: recording == null
          ? null
          : (label: 'View', onPressed: () => openRecording?.call(recording)),
    ),
    stepOf: (target) {
      final run = session.imports.of(target);
      return run?.runningAt == null ? null : runPosition(run!);
    },
  ).attach(session);
  session.onImportStepFailed = (run, index) => showFailure(
    'Step ${index + 1} of ${run.steps.length} failed',
    detail: '${run.name}: ${run.error}',
    action: (label: 'Retry', onPressed: () => session.imports.retry(run)),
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
    await openTapped();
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

/// The licenses of the speech recognition library and its models.
Stream<LicenseEntry> _speechLicenses() async* {
  for (final name in ['TinyASR', 'Silero VAD']) {
    yield LicenseEntryWithLineBreaks([
      name,
    ], await rootBundle.loadString('assets/licenses/$name.txt'));
  }
}

/// The licenses of the fonts bundled for shared videos.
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
