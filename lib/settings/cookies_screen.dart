import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../importing/cookie_sites.dart';
import '../importing/video_downloader.dart';
import '../library/library_actions.dart';
import '../ui/confirm_dialog.dart';
import '../ui/dates.dart';
import '../ui/notice.dart';
import '../ui/sheet.dart';
import 'settings_group.dart';

/// The sites yt-dlp has cookies for, sign-ins to more, and the cookies file
/// import.
class CookiesScreen extends StatelessWidget {
  const CookiesScreen({super.key, required this.sites});

  final CookieSites sites;

  Future<void> _signIn(BuildContext context) async {
    const other = '';
    final url = await showSheet<String>(
      context,
      builder: (context) => SheetBody(
        title: 'Sign in to',
        children: [
          for (final (name, url) in cookieSiteChoices)
            SheetOption(
              leading: const Icon(Symbols.public),
              title: name,
              onTap: () => Navigator.pop(context, url),
            ),
          const SheetDivider(),
          SheetOption(
            leading: const Icon(Symbols.add),
            title: 'Other site',
            onTap: () => Navigator.pop(context, other),
          ),
        ],
      ),
    );
    if (url == null || !context.mounted) return;
    var address = url;
    if (url == other) {
      final typed = await promptName(
        context,
        title: 'Site address',
        action: 'Open',
        keyboardType: .url,
      );
      final host = typed == null ? null : siteHost(typed);
      if (typed == null) return;
      if (host == null) {
        showFailure('That is not a site address');
        return;
      }
      address = 'https://$host';
    }
    try {
      if (!await sites.signIn(address)) return;
      showNotice('Signed in to ${cookieHostFor(address)}');
    } on DownloadFailure catch (e) {
      showFailure('Could not sign in', detail: e.message);
    }
  }

  Future<void> _import() async {
    final picked = await FilePicker.pickFile();
    final path = picked?.path;
    try {
      if (path == null) return;
      if (await sites.importFile(path)) {
        showNotice('Cookies imported');
      } else {
        showFailure('That file has no cookies in it');
      }
    } on DownloadFailure catch (e) {
      showFailure('Could not import the cookies', detail: e.message);
    } finally {
      await FilePicker.clearTemporaryFiles();
    }
  }

  Future<void> _signOutAll(BuildContext context) async {
    final go = await confirmAction(
      context,
      title: 'Sign out of all sites?',
      body: 'yt-dlp will download as if signed out everywhere.',
      action: 'Sign out',
      destructive: true,
    );
    if (go) await sites.signOutAll();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cookies')),
      body: ListenableBuilder(
        listenable: sites.settings,
        builder: (context, _) {
          final now = DateTime.now();
          final signedIn = sites.sites;
          final imported = sites.imported;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              if (signedIn.isNotEmpty || imported != null) ...[
                const SettingsHeading('Signed in'),
                SettingsGroup([
                  for (final site in signedIn)
                    SettingsRow(
                      icon: Symbols.public,
                      title: site.host,
                      value: 'Signed in ${shortDate(site.at, now)}',
                      trailing: IconButton(
                        tooltip: 'Sign out',
                        icon: const Icon(Symbols.logout),
                        onPressed: () => sites.signOut(site.host),
                      ),
                    ),
                  if (imported != null)
                    SettingsRow(
                      icon: Symbols.description,
                      title: 'Imported cookies file',
                      value: 'Imported ${shortDate(imported, now)}',
                      trailing: IconButton(
                        tooltip: 'Remove',
                        icon: const Icon(Symbols.logout),
                        onPressed: sites.forgetImport,
                      ),
                    ),
                ]),
              ],
              const SettingsHeading('Add'),
              SettingsGroup([
                SettingsRow(
                  icon: Symbols.login,
                  title: 'Sign in to a site',
                  page: true,
                  onTap: () => _signIn(context),
                ),
                SettingsRow(
                  icon: Symbols.upload_file,
                  title: 'Import cookies.txt',
                  onTap: _import,
                ),
              ]),
              if (signedIn.isNotEmpty || imported != null) ...[
                const SizedBox(height: 24),
                SettingsGroup([
                  ListTile(
                    leading: Icon(
                      Symbols.delete,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    title: Text(
                      'Sign out of all sites',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    onTap: () => _signOutAll(context),
                  ),
                ]),
              ],
            ],
          );
        },
      ),
    );
  }
}
