import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;

import 'job.dart';
import 'progress_text.dart';
import 'settings.dart';

const _latestRelease =
    'https://api.github.com/repos/Remls/Thoth/releases/latest';

class UpdateException implements Exception {
  const UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The version number of the installed app.
final installedVersion = PackageInfo.fromPlatform().then((i) => i.version);

/// A file attached to a release.
typedef ReleaseAsset = ({String name, String url, int size});

/// A published release of the app.
class AppRelease {
  const AppRelease({
    required this.version,
    required this.notes,
    required this.page,
    required this.assets,
  });

  /// The version number, without the tag's leading "v".
  final String version;
  final String notes;

  /// The release's page on GitHub.
  final String page;
  final List<ReleaseAsset> assets;
}

/// The latest published release on GitHub.
Future<AppRelease> latestRelease(http.Client client) async {
  final res = await client.get(
    Uri.parse(_latestRelease),
    headers: {'Accept': 'application/vnd.github+json'},
  );
  if (res.statusCode != 200) {
    throw UpdateException('GitHub answered with HTTP ${res.statusCode}');
  }
  final data = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
  final tag = data['tag_name'] as String? ?? '';
  return AppRelease(
    version: tag.startsWith('v') ? tag.substring(1) : tag,
    notes: data['body'] as String? ?? '',
    page: data['html_url'] as String? ?? '',
    assets: [
      for (final a in (data['assets'] as List? ?? const []).cast<Map>())
        if (a['name'] is String && a['browser_download_url'] is String)
          (
            name: a['name'] as String,
            url: a['browser_download_url'] as String,
            size: a['size'] as int? ?? 0,
          ),
    ],
  );
}

/// Whether version [latest] comes after [current], comparing dotted
/// numbers part by part.
bool isNewerVersion(String latest, String current) {
  List<int> parts(String v) => [
    for (final p in v.split('+').first.split('.')) int.tryParse(p) ?? 0,
  ];
  final a = parts(latest);
  final b = parts(current);
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// The system's side of updating: installing a download, and the
/// notification that announces a release.
abstract class UpdateInstaller {
  /// The CPU types the phone runs, preferred first.
  Future<List<String>> abis();

  /// Hands [apk] to the system installer.
  Future<void> install(File apk);

  /// Posts a notification that opens the About page when tapped.
  Future<void> notify(String title, String text);
}

class AndroidUpdateInstaller implements UpdateInstaller {
  const AndroidUpdateInstaller();

  static const _channel = MethodChannel('thoth/updates');

  @override
  Future<List<String>> abis() async =>
      (await _channel.invokeListMethod<String>('abis')) ?? const [];

  @override
  Future<void> install(File apk) =>
      _channel.invokeMethod('install', {'path': apk.path});

  @override
  Future<void> notify(String title, String text) =>
      _channel.invokeMethod('notify', {'title': title, 'text': text});
}

/// The app's [UpdateWatcher], set up when the app starts.
late final UpdateWatcher appUpdates;

/// Keeps track of whether a release newer than the [installed] version is
/// out, checking [fetch] at most once a day on its own and announcing each
/// new version once.
class UpdateWatcher extends ChangeNotifier {
  UpdateWatcher({
    required this.settings,
    required this.installed,
    required this.fetch,
    this.announce,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Settings settings;
  final String installed;
  final Future<AppRelease> Function() fetch;

  /// Tells the user about a newer release found by a check of its own.
  final Future<void> Function(AppRelease release)? announce;
  final DateTime Function() _now;

  /// The latest release a check found while the app has been running.
  AppRelease? release;

  /// The version of a newer release known to be out, or null.
  String? get available {
    final latest = release?.version ?? settings.updateLatest;
    return latest != null && isNewerVersion(latest, installed) ? latest : null;
  }

  /// Looks for the latest release. A [quiet] check announces a newer one
  /// unless it was announced before.
  Future<AppRelease> check({bool quiet = false}) async {
    final latest = await fetch();
    release = latest;
    await settings.setUpdateChecked(_now());
    await settings.setUpdateLatest(latest.version);
    if (quiet &&
        isNewerVersion(latest.version, installed) &&
        settings.updateNotified != latest.version) {
      await announce?.call(latest);
      await settings.setUpdateNotified(latest.version);
    }
    notifyListeners();
    return latest;
  }

  Future<void>? _due;

  /// Checks quietly when the last check was a day ago or more. A failed
  /// check is left for the next time. Calls while one runs share it.
  Future<void> checkIfDue() =>
      _due ??= _checkIfDue().whenComplete(() => _due = null);

  Future<void> _checkIfDue() async {
    final last = settings.updateChecked;
    if (last != null && _now().difference(last) < const Duration(days: 1)) {
      return;
    }
    try {
      await check(quiet: true);
    } on Exception {
      return;
    }
  }
}

/// The APK in [release] built for the first CPU type in [abis] it has a
/// build for, or null when it has none.
ReleaseAsset? apkFor(AppRelease release, List<String> abis) {
  for (final abi in abis) {
    for (final asset in release.assets) {
      if (asset.name.endsWith('-$abi.apk')) return asset;
    }
  }
  return null;
}

/// The folder in [cache] that updates are downloaded into.
Directory _updatesDir(Directory cache) => Directory('${cache.path}/updates');

/// The downloaded update called [name], or null when it is gone.
File? downloadedUpdate(Directory cache, String name) {
  final file = File('${_updatesDir(cache).path}/${p.basename(name)}');
  return file.existsSync() ? file : null;
}

/// The complete download of [asset] in [cache], or null when there is none.
File? completeUpdate(Directory cache, ReleaseAsset asset) {
  final file = downloadedUpdate(cache, asset.name);
  return file?.lengthSync() == asset.size ? file : null;
}

/// Downloads [asset], a build of the app, into [cache].
class UpdateDownloadJob extends Job {
  UpdateDownloadJob(this.asset, this.cache, {super.clientFactory});

  final ReleaseAsset asset;
  final Directory cache;

  /// The downloaded file, once the job is done.
  File? apk;

  @override
  Future<void> perform() async {
    final throttle = Throttle();
    setStatus(formatBytesOf(0, asset.size), progress: 0);
    apk = await downloadUpdate(
      openClient(),
      asset,
      cache,
      onProgress: (done, total) {
        if (!throttle.ready && done != total) return;
        setStatus(
          formatBytesOf(done, total),
          progress: total > 0 ? done / total : null,
        );
      },
    );
  }
}

/// Downloads [asset] into an `updates` folder in [cache], in place of
/// earlier downloads, reporting the bytes received through [onProgress].
Future<File> downloadUpdate(
  http.Client client,
  ReleaseAsset asset,
  Directory cache, {
  void Function(int done, int total)? onProgress,
}) async {
  final dir = _updatesDir(cache);
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  final file = File('${dir.path}/${asset.name}');
  final res = await client.send(http.Request('GET', Uri.parse(asset.url)));
  if (res.statusCode != 200) {
    throw UpdateException('the download failed with HTTP ${res.statusCode}');
  }
  final total = res.contentLength ?? asset.size;
  final sink = file.openWrite();
  var done = 0;
  try {
    await for (final chunk in res.stream) {
      sink.add(chunk);
      done += chunk.length;
      onProgress?.call(done, total);
    }
  } finally {
    await sink.close();
  }
  if (total > 0 && done != total) {
    file.deleteSync();
    throw const UpdateException('the download stopped before the end');
  }
  return file;
}
