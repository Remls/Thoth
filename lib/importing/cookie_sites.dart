import 'dart:convert';

import '../settings/settings.dart';
import 'video_downloader.dart';

/// A site signed in to for yt-dlp: its [host], and when.
typedef CookieSite = ({String host, DateTime at});

const cookieSiteChoices = [
  ('Instagram', 'https://www.instagram.com/accounts/login/'),
  ('TikTok', 'https://www.tiktok.com/login'),
  (
    'YouTube',
    'https://accounts.google.com/ServiceLogin?service=youtube'
        '&continue=https://www.youtube.com/',
  ),
  ('X', 'https://x.com/login'),
  ('Facebook', 'https://www.facebook.com/login'),
];

/// The site in [text] as a lowercase host without `www.`, or null.
String? siteHost(String text) {
  var input = text.trim();
  if (input.isEmpty) return null;
  if (!input.contains('://')) input = 'https://$input';
  final host = Uri.tryParse(input)?.host.toLowerCase() ?? '';
  if (!host.contains('.') || host.startsWith('.') || host.endsWith('.')) {
    return null;
  }
  return host.startsWith('www.') ? host.substring(4) : host;
}

/// The host whose cookies a sign-in at [url] leaves. Google's sign-in stands
/// for YouTube.
String cookieHostFor(String url) {
  final host = siteHost(url) ?? '';
  return host == 'accounts.google.com' ? 'youtube.com' : host;
}

/// The sites signed in to and the imported cookies file, kept in [settings],
/// with the cookies in [downloader].
class CookieSites {
  CookieSites(this.settings, this.downloader, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Settings settings;
  final VideoDownloader downloader;
  final DateTime Function() _now;

  Map<String, Object?> get _stored {
    try {
      final json = jsonDecode(settings.cookieSites ?? '{}');
      return json is Map<String, Object?> ? json : {};
    } on FormatException {
      return {};
    }
  }

  /// The sites signed in to, newest first.
  List<CookieSite> get sites {
    final list = _stored['sites'];
    return [
      if (list is List)
        for (final entry in list)
          if (entry case {'host': final String host, 'at': final int ms})
            (host: host, at: DateTime.fromMillisecondsSinceEpoch(ms)),
    ]..sort((a, b) => b.at.compareTo(a.at));
  }

  DateTime? get imported => switch (_stored['imported']) {
    final int ms => DateTime.fromMillisecondsSinceEpoch(ms),
    _ => null,
  };

  int get count => sites.length + (imported == null ? 0 : 1);

  Future<void> _save(List<CookieSite> sites, DateTime? imported) async {
    await settings.setCookieSites(
      sites.isEmpty && imported == null
          ? null
          : jsonEncode({
              'sites': [
                for (final s in sites)
                  {'host': s.host, 'at': s.at.millisecondsSinceEpoch},
              ],
              'imported': ?imported?.millisecondsSinceEpoch,
            }),
    );
    await downloader.writeCookies([for (final s in sites) s.host]);
  }

  /// Resolves to whether signing in left cookies.
  Future<bool> signIn(String url) async {
    if (!await downloader.signIn(url)) return false;
    final host = cookieHostFor(url);
    await _save([
      (host: host, at: _now()),
      for (final s in sites)
        if (s.host != host) s,
    ], imported);
    return true;
  }

  Future<void> signOut(String host) async {
    await downloader.signOut(host);
    await _save([
      for (final s in sites)
        if (s.host != host) s,
    ], imported);
  }

  /// Resolves to whether the file at [path] held cookies.
  Future<bool> importFile(String path) async {
    if (!await downloader.importCookies(path)) return false;
    await _save(sites, _now());
    return true;
  }

  Future<void> forgetImport() async {
    await downloader.forgetImport();
    await _save(sites, null);
  }

  Future<void> signOutAll() async {
    await downloader.signOutAll();
    await settings.setCookieSites(null);
  }
}
