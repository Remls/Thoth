import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'craig.dart';
import 'craig_icon.dart';
import 'job.dart';
import 'job_panel.dart';
import 'library_actions.dart';
import 'session.dart';
import 'srt.dart';

/// The name offered for a Craig recording that began at [start].
String craigRecordingName(DateTime? start) {
  if (start == null) return 'Craig recording';
  String two(int v) => v.toString().padLeft(2, '0');
  return 'Craig ${start.year}-${two(start.month)}-${two(start.day)} '
      '${two(start.hour)}.${two(start.minute)}';
}

/// Asks for a Craig link, starting with [text], and a name, checking the
/// link with [craig]. Resolves to both, or null when cancelled.
Future<({CraigLink link, String name})?> askCraigLink(
  BuildContext context, {
  required CraigClient craig,
  String text = '',
}) {
  return showDialog(
    context: context,
    builder: (_) => _CraigLinkDialog(craig: craig, text: text),
  );
}

class _CraigLinkDialog extends StatefulWidget {
  const _CraigLinkDialog({required this.craig, required this.text});

  final CraigClient craig;
  final String text;

  @override
  State<_CraigLinkDialog> createState() => _CraigLinkDialogState();
}

class _CraigLinkDialogState extends State<_CraigLinkDialog> {
  late final _link = TextEditingController(text: widget.text);
  final _name = TextEditingController();
  bool _nameEdited = false;

  CraigLink? _checked;
  CraigInfo? _info;
  String? _problem;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _link.addListener(_onLinkChanged);
    _onLinkChanged();
  }

  @override
  void dispose() {
    _link.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _onLinkChanged() async {
    final link = findCraigLink(_link.text);
    if (link == null) {
      setState(() {
        _checked = null;
        _info = null;
        _checking = false;
        _problem = _link.text.trim().isEmpty
            ? null
            : 'This is not a Craig recording link';
      });
      return;
    }
    if (link == _checked) return;
    setState(() {
      _checked = link;
      _info = null;
      _problem = null;
      _checking = true;
    });
    try {
      final info = await widget.craig.info(link);
      if (!mounted || _checked != link) return;
      setState(() {
        _checking = false;
        if (info.live) {
          _problem = 'This recording is still going';
        } else if (info.tracks == 0) {
          _problem = 'This recording has no one in it';
        } else {
          _info = info;
          if (!_nameEdited) _name.text = craigRecordingName(info.startTime);
        }
      });
    } on Object catch (e) {
      if (!mounted || _checked != link) return;
      setState(() {
        _checking = false;
        _problem = e is CraigException ? e.message : 'Could not reach Craig';
      });
    }
  }

  String _describe(CraigInfo info) {
    final speakers = '${info.tracks} ${info.tracks == 1 ? 'track' : 'tracks'}';
    final length = info.duration;
    return length == null ? speakers : '$speakers, ${formatClock(length)}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final info = _info;
    final ready = info != null && _name.text.trim().isNotEmpty;
    return AlertDialog(
      icon: const CraigIcon(),
      title: const Text('Import Craig link'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            TextField(
              controller: _link,
              autofocus: widget.text.isEmpty,
              keyboardType: .url,
              decoration: InputDecoration(
                labelText: 'Link',
                errorText: _problem,
                helperText: info == null ? null : _describe(info),
                suffixIcon: _checking
                    ? const Padding(
                        padding: EdgeInsets.all(14),
                        child: SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              enabled: info != null,
              textCapitalization: .sentences,
              decoration: InputDecoration(
                labelText: 'Name',
                suffixText: '.m4a',
                suffixStyle: theme.textTheme.bodyLarge?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              onChanged: (_) => setState(() => _nameEdited = true),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: ready
              ? () => Navigator.pop(context, (
                  link: _checked!,
                  name: _name.text.trim(),
                ))
              : null,
          child: const Text('Next'),
        ),
      ],
    );
  }
}

/// Asks for a Craig link, starting with [text], and a folder, then imports
/// the recording with a progress dialog. Resolves to the imported
/// recording, or null.
Future<File?> importCraigLink(
  BuildContext context,
  Session session, {
  String text = '',
}) async {
  final client = session.httpClient();
  final ({CraigLink link, String name})? asked;
  try {
    asked = await askCraigLink(context, craig: CraigClient(client), text: text);
  } finally {
    client.close();
  }
  if (asked == null || !context.mounted) return null;
  final library = session.library;
  final open = session.recording?.file.parent;
  final choice = await pickFolder(
    context,
    library,
    title: 'Import ${asked.name}',
    action: 'Import',
    initial: open == null || open.path == library.root.path ? null : open,
  );
  if (choice == null || !context.mounted) return null;

  final job = session.startCraigImport(
    asked.link,
    choice.folder ?? library.root,
    asked.name,
  );
  await showJobProgress(context, job, title: 'Importing from Craig');
  if (!context.mounted) return null;
  final messenger = ScaffoldMessenger.of(context);
  switch (job.state) {
    case JobState.done:
      return job.result;
    case JobState.failed:
      messenger.showSnackBar(
        SnackBar(content: Text('Import failed: ${job.error}'), persist: false),
      );
    default:
      messenger.showSnackBar(
        const SnackBar(content: Text('Import cancelled'), persist: false),
      );
  }
  return null;
}
