import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../jobs/job.dart';
import '../jobs/job_keeper.dart';
import '../session.dart';
import '../ui/dates.dart';
import '../ui/markdown_view.dart';
import '../ui/notice.dart';
import '../ui/open_link.dart';
import '../ui/progress_text.dart';
import 'settings_group.dart';
import 'updates.dart';

/// The app's version, a check for a newer release, its licenses, and who
/// made it.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key, required this.session});

  final Session session;

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  bool _checking = false;

  AppRelease? get _latest => appUpdates.release;
  String? _failure;
  String? _version;

  @override
  void initState() {
    super.initState();
    installedVersion.then((v) {
      if (mounted) setState(() => _version = v);
    });
    if (appUpdates.available != null && _latest == null) _check();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _failure = null;
    });
    try {
      await appUpdates.check();
    } catch (e) {
      if (mounted) setState(() => _failure = 'Could not check: $e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  String? get _checkStatus {
    if (_checking) return 'Checking…';
    if (_failure != null) return _failure;
    final latest = _latest;
    final version = _version;
    if (latest != null && version != null) {
      return isNewerVersion(latest.version, version)
          ? 'Version ${latest.version} is available'
          : latestVersionText;
    }
    return lastChecked(widget.session.settings.updateChecked, DateTime.now());
  }

  bool get _updateFound {
    final latest = _latest;
    final version = _version;
    return !_checking &&
        latest != null &&
        version != null &&
        isNewerVersion(latest.version, version);
  }

  /// Shows [release]'s notes, then downloads the build for this phone,
  /// unless it is there already, and hands it to the system installer.
  Future<void> _update(AppRelease release) async {
    const installer = UpdateInstaller();
    final asset = apkFor(release, await installer.abis());
    final cache = await getTemporaryDirectory();
    if (!mounted) return;
    if (asset == null) {
      showNotice('This release has no build for this phone');
      return;
    }
    var apk = completeUpdate(cache, asset);
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Thoth ${release.version}'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: .start,
            children: [
              if (release.notes.trim().isNotEmpty)
                Flexible(
                  child: MarkdownView(
                    release.notes.trim(),
                    padding: EdgeInsets.zero,
                  ),
                ),
              if (apk == null) ...[
                const SizedBox(height: 8),
                Text(
                  'Download size ${formatBytes(asset.size)}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(apk == null ? 'Download and install' : 'Install'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    apk ??= await _downloadUpdate(release, asset, cache);
    if (apk == null || !appOnScreen) return;
    try {
      await installer.install(apk);
    } on PlatformException catch (e) {
      showFailure('Could not open the installer', detail: e.message);
    }
  }

  /// Downloads [asset] behind a dialog. Null when that fails or is
  /// cancelled.
  Future<File?> _downloadUpdate(
    AppRelease release,
    ReleaseAsset asset,
    Directory cache,
  ) async {
    final job = UpdateDownloadJob(asset, cache);
    final navigator = Navigator.of(context);
    final dialog = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Downloading update'),
          content: ListenableBuilder(
            listenable: job,
            builder: (context, _) => Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                LinearProgressIndicator(value: job.progress),
                const SizedBox(height: 12),
                Text(job.status),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: job.cancel, child: const Text('Cancel')),
          ],
        ),
      ),
    );
    unawaited(navigator.push(dialog));
    await widget.session.runAppJob(.appUpdate, 'Thoth ${release.version}', job);
    if (dialog.isActive) navigator.removeRoute(dialog);
    if (job.state == JobState.failed) {
      showFailure('Could not download the update', detail: job.error);
    }
    return job.apk;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final link = TextStyle(
      color: theme.colorScheme.primary,
      fontWeight: FontWeight.w600,
    );
    TextSpan linked(String text, String url) => TextSpan(
      text: text,
      style: link,
      recognizer: TapGestureRecognizer()..onTap = () => openLink(url),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('About')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const SettingsHeading('About the app'),
          SettingsGroup([
            SettingsRow(icon: Symbols.info, title: 'Version', value: _version),
            SettingsRow(
              icon: Symbols.system_update,
              title: 'Check for updates',
              value: _checkStatus,
              trailing: _checking
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : _updateFound
                  ? FilledButton(
                      onPressed: () => _update(_latest!),
                      child: const Text('Update'),
                    )
                  : null,
              onTap: _checking ? () {} : _check,
            ),
            SettingsRow(
              icon: Symbols.description,
              title: 'Open-source licenses',
              page: true,
              onTap: () =>
                  showLicensePage(context: context, applicationName: 'Thoth'),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'Created by '),
                  linked('Remls', 'https://remls.io'),
                  const TextSpan(text: '.\nThis project is open source on '),
                  linked('GitHub', 'https://github.com/Remls/Thoth'),
                  const TextSpan(
                    text:
                        '.\nThis tool is free to use, and will always remain '
                        'that way.\nIf you found it useful, consider supporting '
                        'me on ',
                  ),
                  linked('Ko-fi', 'https://ko-fi.com/remls'),
                  const TextSpan(text: '.'),
                ],
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.6,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
