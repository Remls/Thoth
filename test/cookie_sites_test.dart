import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thoth/cookie_sites.dart';
import 'package:thoth/settings.dart';

import 'fake_video_downloader.dart';
import 'settings_test.dart' show MemorySecretStore;

void main() {
  late Settings settings;
  late FakeVideoDownloader downloader;
  late CookieSites sites;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await Settings.load(
      await SharedPreferences.getInstance(),
      MemorySecretStore(),
    );
    downloader = FakeVideoDownloader();
    now = DateTime(2026, 3, 1);
    sites = CookieSites(settings, downloader, now: () => now);
  });

  test('siteHost takes an address or a bare host', () {
    expect(siteHost('https://www.Example.com/login'), 'example.com');
    expect(siteHost('video.example.org'), 'video.example.org');
    expect(siteHost('not a site'), isNull);
    expect(siteHost(''), isNull);
    expect(cookieHostFor(cookieSiteChoices[2].$2), 'youtube.com');
  });

  test('signing in keeps the site and writes its cookies', () async {
    expect(await sites.signIn('https://www.example.com/login'), isTrue);
    now = DateTime(2026, 3, 2);
    await sites.signIn('https://other.example.org');
    expect(
      [for (final s in sites.sites) s.host],
      ['other.example.org', 'example.com'],
    );
    expect(downloader.written, ['other.example.org', 'example.com']);
    expect(sites.count, 2);

    await sites.signOut('example.com');
    expect([for (final s in sites.sites) s.host], ['other.example.org']);
    expect(downloader.written, ['other.example.org']);
  });

  test('a sign-in left without cookies keeps nothing', () async {
    downloader.signInWorks = false;
    expect(await sites.signIn('https://example.com'), isFalse);
    expect(sites.count, 0);
    expect(settings.cookieSites, isNull);
  });

  test('an imported file counts until it is forgotten', () async {
    await sites.importFile('/tmp/cookies.txt');
    expect(sites.imported, now);
    expect(sites.count, 1);
    await sites.forgetImport();
    expect(sites.imported, isNull);
    expect(settings.cookieSites, isNull);
  });

  test('signing out of all forgets everything', () async {
    await sites.signIn('https://example.com');
    await sites.importFile('/tmp/cookies.txt');
    await sites.signOutAll();
    expect(sites.count, 0);
    expect(downloader.hasImport, isFalse);
  });

  test('shortDate adds the year only when it differs', () {
    expect(shortDate(DateTime(2026, 3, 1), DateTime(2026, 5, 5)), '1 Mar');
    expect(
      shortDate(DateTime(2025, 12, 9), DateTime(2026, 5, 5)),
      '9 Dec 2025',
    );
  });
}
