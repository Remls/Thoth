import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'action_strip.dart';
import 'confirm_dialog.dart';
import 'job.dart';
import 'job_panel.dart';
import 'language_picker.dart';
import 'markdown_view.dart';
import 'notice.dart';
import 'session.dart';
import 'settings.dart';
import 'share_sheet.dart';
import 'text_jobs.dart';
import 'transcriber_choice.dart';

const _notes = {
  FolderSummaryMode.flat:
      'All transcripts are combined and summarized in one pass. Recordings '
      'without a transcript or translation get one first.',
  FolderSummaryMode.hierarchical:
      'Each recording is summarized, then those summaries are combined. '
      'Missing transcripts, translations and summaries are generated first.',
};

/// The flat and hierarchical summaries of one folder.
class FolderScreen extends StatefulWidget {
  const FolderScreen({
    super.key,
    required this.session,
    required this.folder,
    required this.onOpenSettings,
  });

  final Session session;
  final Directory folder;
  final VoidCallback onOpenSettings;

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  Session get session => widget.session;
  Directory get folder => widget.folder;

  /// The language chosen for untranscribed recordings, starting from the
  /// default in Settings.
  late var _lang = session.transcribeLang;

  /// What was chosen to transcribe them with, or null for the default in
  /// Settings.
  TranscriptionProvider? _transcribeWith;

  void _start(BuildContext context, FolderSummaryMode mode) {
    final problem = session.startFolderSummary(
      folder,
      mode,
      _lang,
      provider: _transcribeWith,
    );
    if (problem == null) return;
    showNotice(
      problem,
      action: problem == Session.busyMessage
          ? null
          : (label: 'Settings', onPressed: widget.onOpenSettings),
    );
  }

  Future<void> _regenerate(BuildContext context, FolderSummaryMode mode) async {
    if (await confirmRegenerate(context, what: 'summary') && context.mounted) {
      _start(context, mode);
    }
  }

  @override
  Widget build(BuildContext context) {
    const modes = FolderSummaryMode.values;
    return DefaultTabController(
      length: modes.length,
      child: ListenableBuilder(
        listenable: Listenable.merge([session, session.settings]),
        builder: (context, _) => Scaffold(
          appBar: AppBar(
            title: Text(p.basename(folder.path)),
            bottom: const TabBar(
              tabs: [
                Tab(text: 'Flat summary'),
                Tab(text: 'Hierarchical'),
              ],
            ),
          ),
          body: TabBarView(
            children: [for (final mode in modes) _body(context, mode)],
          ),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, FolderSummaryMode mode) {
    final job = session.jobFor(folderJobKind(mode), folder.path);
    final file = session.library.folderSummaryFile(folder, mode.fileKey);
    if (file.existsSync() && job?.state != JobState.running) {
      final summary = file.readAsStringSync();
      return Column(
        children: [
          ActionStrip(
            actions: [
              TextButton.icon(
                onPressed: () =>
                    shareText(summary.trim(), subject: p.basename(folder.path)),
                icon: const Icon(Symbols.share, size: 18),
                label: const Text('Share'),
              ),
              TextButton.icon(
                onPressed: () => _regenerate(context, mode),
                icon: const Icon(Symbols.refresh, size: 18),
                label: const Text('Regenerate'),
              ),
            ],
          ),
          Expanded(child: MarkdownView(summary)),
        ],
      );
    }
    return JobPanel(
      icon: Symbols.summarize,
      title: 'No summary yet',
      note: _notes[mode],
      actionLabel: 'Generate',
      job: job,
      options: Column(
        mainAxisSize: .min,
        children: [
          LanguageRow(
            label: 'Language of untranscribed recordings',
            languages: session.languages,
            lookup: session.languageLookup,
            value: _lang,
            onChanged: (code) => setState(() => _lang = code),
          ),
          TranscriberChoice(
            session: session,
            lang: _lang,
            value: _transcribeWith,
            onChanged: (provider) => setState(() => _transcribeWith = provider),
          ),
        ],
      ),
      onStart: () => _start(context, mode),
    );
  }
}
