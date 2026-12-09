import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'craig.dart';
import 'craig_icon.dart';
import 'craig_import.dart';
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
  Timer? _wait;

  static const _settle = Duration(milliseconds: 500);

  @override
  void initState() {
    super.initState();
    _link.addListener(_onLinkChanged);
    _onLinkChanged(now: true);
  }

  @override
  void dispose() {
    _wait?.cancel();
    _link.dispose();
    _name.dispose();
    super.dispose();
  }

  void _onLinkChanged({bool now = false}) {
    final link = findCraigLink(_link.text);
    if (link == null) {
      _wait?.cancel();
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
    _wait?.cancel();
    setState(() {
      _checked = link;
      _info = null;
      _problem = null;
      _checking = true;
    });
    if (now) {
      _check(link);
    } else {
      _wait = Timer(_settle, () => _check(link));
    }
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    if (text == null || !mounted) return;
    _link.removeListener(_onLinkChanged);
    _link.text = text.trim();
    _link.addListener(_onLinkChanged);
    _onLinkChanged(now: true);
  }

  Future<void> _check(CraigLink link) async {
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
                    : _link.text.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Symbols.close),
                        tooltip: 'Clear',
                        onPressed: _link.clear,
                      )
                    : IconButton(
                        icon: const Icon(Symbols.content_paste),
                        tooltip: 'Paste',
                        onPressed: _paste,
                      ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              enabled: info != null,
              textCapitalization: .sentences,
              decoration: InputDecoration(
                labelText: 'Name',
                suffixText: craigImportExt,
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

/// Asks for a Craig link, starting with [text], and a folder, then starts
/// importing the recording, calls [onStarted] with the job, and shows its
/// progress. Resolves to the job once the dialog closes, still running if
/// the user hid it, or to null when nothing started.
Future<CraigImportJob?> importCraigLink(
  BuildContext context,
  Session session, {
  String text = '',
  ValueChanged<CraigImportJob>? onStarted,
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

  final folder = choice.folder ?? library.root;
  final problem = session.craigImportProblem(folder, asked.name);
  if (problem != null) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(problem), persist: false));
    return null;
  }
  final job = session.startCraigImport(asked.link, folder, asked.name);
  onStarted?.call(job);
  await showCraigImportProgress(context, job);
  return job;
}

/// Shows how [job] is getting on until it ends or the user hides it.
Future<void> showCraigImportProgress(
  BuildContext context,
  CraigImportJob job,
) => showJobProgress(
  context,
  job,
  title: 'Importing from Craig',
  canHide: true,
  showElapsed: true,
);

/// What became of [job], once it has ended.
String craigImportEnding(CraigImportJob job) => switch (job.state) {
  JobState.done => 'Imported ${job.outputStem}',
  JobState.failed => 'Import failed: ${job.error}',
  _ => 'Import cancelled',
};
