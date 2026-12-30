import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../importing/video_downloader.dart';
import '../ui/dates.dart';
import '../ui/notice.dart';
import 'settings.dart';
import 'settings_group.dart';

/// The settings row for yt-dlp, with its version once known.
class YtdlpRow extends StatefulWidget {
  const YtdlpRow({super.key, required this.downloader, required this.onTap});

  final VideoDownloader downloader;
  final VoidCallback onTap;

  @override
  State<YtdlpRow> createState() => _YtdlpRowState();
}

class _YtdlpRowState extends State<YtdlpRow> {
  String? _version;

  @override
  void initState() {
    super.initState();
    widget.downloader.version().then((v) {
      if (mounted) setState(() => _version = v);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) => SettingsRow(
    icon: Symbols.info,
    title: 'About yt-dlp',
    value: _version == null ? null : 'Version $_version',
    page: true,
    onTap: widget.onTap,
  );
}

/// yt-dlp's version and a check for a newer one.
class YtdlpScreen extends StatefulWidget {
  const YtdlpScreen({
    super.key,
    required this.settings,
    required this.downloader,
  });

  final Settings settings;
  final VideoDownloader downloader;

  @override
  State<YtdlpScreen> createState() => _YtdlpScreenState();
}

class _YtdlpScreenState extends State<YtdlpScreen> {
  String? _version;
  bool _updating = false;

  /// Whether a check has left yt-dlp at its latest version while this
  /// screen has been open.
  bool _latest = false;

  @override
  void initState() {
    super.initState();
    widget.downloader.version().then((v) {
      if (mounted) setState(() => _version = v);
    }, onError: (_) {});
  }

  Future<void> _update() async {
    setState(() => _updating = true);
    try {
      final updated = await widget.downloader.update();
      await widget.settings.setYtdlpChecked(DateTime.now());
      if (mounted) {
        setState(() {
          _latest = true;
          _version = updated ?? _version;
        });
      }
      if (updated != null) showNotice('Updated to yt-dlp $updated');
    } on DownloadFailure catch (e) {
      showFailure('Could not update yt-dlp', detail: e.message);
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('About yt-dlp')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          SettingsGroup([
            SettingsRow(icon: Symbols.info, title: 'Version', value: _version),
            SettingsRow(
              icon: Symbols.system_update,
              title: 'Check for updates',
              value: _updating
                  ? 'Checking…'
                  : _latest
                  ? latestVersionText
                  : lastChecked(widget.settings.ytdlpChecked, DateTime.now()),
              trailing: _updating
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: _updating ? () {} : _update,
            ),
          ]),
        ],
      ),
    );
  }
}
