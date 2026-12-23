import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'combine.dart';
import 'job.dart';
import 'job_panel.dart';
import 'library.dart';
import 'notice.dart';
import 'rechunk.dart';
import 'session.dart';
import 'share_video.dart';
import 'trim.dart';
import 'trim_job.dart';
import 'trim_picker.dart';

/// Asks for the part of [recording] to keep, then for its name, and saves it
/// as a new recording. The part is picked with the lines of [track] first.
/// Resolves to the new recording, or null when none was made.
Future<File?> trimRecording(
  BuildContext context,
  Session session,
  Recording recording, {
  SubtitleTrack? track,
}) => openTrimScreen<File>(
  context,
  session,
  recording,
  track: track,
  done: 'Next',
  onDone: (context, range) async {
    final saved = await Navigator.push<File>(
      context,
      MaterialPageRoute(
        builder: (_) => SaveTrimScreen(
          session: session,
          recording: recording,
          range: range,
        ),
      ),
    );
    if (saved != null && context.mounted) Navigator.pop(context, saved);
  },
);

/// Names the [range] of [recording] to keep, describes the outcome, and
/// saves it. Pops with the new recording, or with nothing to pick the range
/// again.
class SaveTrimScreen extends StatefulWidget {
  const SaveTrimScreen({
    super.key,
    required this.session,
    required this.recording,
    required this.range,
  });

  final Session session;
  final Recording recording;
  final TrimRange range;

  @override
  State<SaveTrimScreen> createState() => _SaveTrimScreenState();
}

class _SaveTrimScreenState extends State<SaveTrimScreen> {
  late final _folder = widget.recording.file.parent;
  late final _name = TextEditingController(
    text: widget.session.library.freeStem(
      _folder,
      '${widget.recording.name} (trimmed)',
    ),
  );
  late final _carry = SplitCarry.of([
    CombinePart.load(
      widget.session.library,
      widget.recording.file,
      widget.range.total / 1000,
    ),
  ]);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final session = widget.session;
    if (session.recordingBusy(widget.recording.relPath)) {
      showNotice('Wait for the running job to finish');
      return;
    }
    final job = session.startTrim(widget.recording, widget.range, _name.text);
    await showJobProgress(context, job, title: 'Trimming');
    if (!mounted) return;
    switch (job.state) {
      case JobState.done:
        Navigator.pop(context, job.result);
      case JobState.failed:
        showFailure('Trim failed', detail: job.error);
      default:
        showNotice('Trim cancelled');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final range = widget.range;
    final nameProblem = widget.session.newNameProblem(_folder, _name.text);
    return Scaffold(
      appBar: AppBar(title: const Text('Trim recording')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          ListTile(
            leading: const Icon(Symbols.content_cut),
            title: const Text('Trim'),
            subtitle: Text(
              range.isWhole
                  ? 'Whole recording'
                  : '${formatTime(range.start)} to ${formatTime(range.end)} '
                        '(${formatTime(range.end - range.start)})',
            ),
            trailing: const Icon(Symbols.chevron_right),
            onTap: () => Navigator.pop(context),
          ),
          if (range.isWhole)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                'Pick a part shorter than the whole recording.',
                style: TextStyle(color: theme.colorScheme.error),
              ),
            )
          else ...[
            const SectionHeading('Name'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _name,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  suffixText: trimmedExtension(
                    widget.recording.file,
                    picture: widget.recording.isVideo,
                  ),
                  errorText: nameProblem,
                ),
                onChanged: (_) => setState(() {}),
              ),
            ),
            const SectionHeading('What will happen'),
            for (final line in describeTrim(
              widget.recording,
              range,
              carry: _carry,
              languageName: (code) =>
                  widget.session.languages.resolve(code).name,
            ))
              BulletLine(line),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
              child: FilledButton(
                onPressed: nameProblem == null ? _run : null,
                child: const Text('Trim'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
