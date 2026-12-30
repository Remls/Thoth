import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/model_names.dart';
import '../ai/text_provider.dart';
import '../jobs/job.dart';
import '../library/recording_meta.dart';
import '../session.dart';
import '../speakers/speaker_picker.dart';
import '../speakers/speakers.dart';
import '../ui/confirm_dialog.dart';
import '../ui/notice.dart';
import '../ui/sheet.dart';
import 'voice_over.dart';
import 'voices.dart';

/// Shows the voices of the open recording's voice-over of its translation
/// into [lang], and what can be done with it.
Future<void> showVoiceOverSheet(
  BuildContext context,
  Session session,
  String lang, {
  required VoidCallback onSettings,
}) => showSheet<void>(
  context,
  builder: (context) => ListenableBuilder(
    listenable: session,
    builder: (context, _) => _VoiceOverSheet(session, lang, onSettings),
  ),
);

/// Folds [gender] when it is open, else opens it.
void _toggle(Set<String> folded, String gender) {
  if (!folded.remove(gender)) folded.add(gender);
}

class _VoiceOverSheet extends StatelessWidget {
  const _VoiceOverSheet(this.session, this.lang, this.onSettings);

  final Session session;
  final String lang;
  final VoidCallback onSettings;

  String get _name => '${session.languages.resolve(lang).name} voice-over';

  void _start(
    BuildContext context, {
    bool keepUnchanged = false,
    bool startOver = false,
  }) {
    final problem = session.startVoiceOver(
      session.recording!,
      lang,
      keepUnchanged: keepUnchanged,
      startOver: startOver,
    );
    if (problem == null) {
      final job = session.jobFor(
        JobKind.voiceOver,
        session.recording!.relPath,
        lang: lang,
      )!;
      void ended() {
        if (job.state == JobState.running) return;
        job.removeListener(ended);
        if (job.state == JobState.failed) {
          showFailure('Voice-over failed', detail: job.error);
        }
      }

      job.addListener(ended);
      return Navigator.pop(context);
    }
    _showProblem(context, problem);
  }

  void _showProblem(BuildContext context, String problem) => showNotice(
    problem,
    action: problem == Session.busyMessage
        ? null
        : (
            label: 'Settings',
            onPressed: () {
              if (context.mounted) Navigator.pop(context);
              onSettings();
            },
          ),
  );

  Future<void> _regenerate(BuildContext context, String cost) async {
    final confirmed = await confirmRegenerate(
      context,
      what: _name,
      options: Text(cost),
    );
    if (confirmed && context.mounted) _start(context);
  }

  Future<void> _startOver(BuildContext context, String cost) async {
    final confirmed = await confirmAction(
      context,
      title: 'Start over?',
      body:
          'The saved speech is deleted, and all of it is made again with '
          '${session.settings.voiceModelName}.\n\n$cost',
      action: 'Start over',
      destructive: true,
    );
    if (confirmed && context.mounted) _start(context, startOver: true);
  }

  Future<void> _delete(BuildContext context) async {
    final delete = await confirmAction(
      context,
      title: 'Delete the $_name?',
      body: 'This cannot be undone.',
      action: 'Delete',
      destructive: true,
    );
    if (!delete || !context.mounted) return;
    session.deleteOutput(JobKind.voiceOver, lang: lang);
    Navigator.pop(context);
  }

  Future<void> _pickVoice(
    BuildContext context,
    String speaker,
    String current,
  ) async {
    const more = '';
    final folded = <String>{};
    final listed = voices.any((voice) => voice.name == current);
    var picked = await showSheet<String>(
      context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => SheetBody(
          title: 'Voice',
          children: [
            for (final MapEntry(key: gender, value: group) in byGender(
              voices,
              genderOf: (voice) => voice.gender,
              nameOf: (voice) => voice.name,
            ).entries) ...[
              SheetFold(
                title: gender,
                open: !folded.contains(gender),
                onTap: () => setState(() => _toggle(folded, gender)),
              ),
              if (!folded.contains(gender))
                for (final voice in group)
                  SheetOption(
                    title: voice.name,
                    subtitle: voice.about,
                    selected: voice.name == current,
                    onTap: () => Navigator.pop(context, voice.name),
                  ),
            ],
            const SheetDivider(),
            SheetOption(
              leading: const Icon(Symbols.add),
              title: 'More voices…',
              subtitle: listed ? null : current,
              selected: !listed,
              onTap: () => Navigator.pop(context, more),
            ),
          ],
        ),
      ),
    );
    if (picked == more) {
      if (!context.mounted) return;
      if (session.settings.geminiKey.isEmpty) {
        return _showProblem(context, TextProvider.gemini.noKey);
      }
      picked = await showSheet<String>(
        context,
        builder: (context) => SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.85,
          child: _VoiceLibrary(session, lang, current),
        ),
      );
    }
    if (picked != null && picked != current) session.setVoice(speaker, picked);
  }

  @override
  Widget build(BuildContext context) {
    final recording = session.recording;
    if (recording == null) return const SizedBox();
    final job = session.jobFor(
      JobKind.voiceOver,
      recording.relPath,
      lang: lang,
    );
    final theme = Theme.of(context);
    final library = session.library;
    final passages = voiceOverPassages(library, recording.file, lang);
    final voiceOf = voicesFor([
      for (final passage in passages) passage.speaker,
    ], readMeta(library, recording.file).voices);
    final made = recording.voiceOvers.contains(lang);
    final spoken = made ? readVoiceOver(library, recording.file, lang) : null;
    final changed = made && voiceOverIsOld(passages, spoken);
    final old = changed || (spoken != null && voiceOverIsLate(spoken));
    final settings = session.settings;
    final saved = savedSpeech(library, recording.file, lang, passages);
    final unfinished = saved != null;
    final had = {
      ...?saved?.said,
      if (old)
        for (final s in spoken ?? const <SpokenPassage>[])
          if (!s.cut) (s.voice, s.text),
    };
    final savedText = savedPassagesText(
      passagesSaved(passages, had),
      passages.length,
    );
    final cost = requestsText(
      passagesToSpeak(passages, had).length,
      settings.voiceLimit(saved?.model ?? settings.voiceModel),
    );
    final fullCost = requestsText(
      passagesToSpeak(passages, const {}).length,
      settings.voiceLimit(settings.voiceModel),
    );
    final error = job?.state == JobState.failed ? job!.error ?? 'Failed' : null;
    Widget line(String text, Color color) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Text(text, style: TextStyle(color: color)),
    );
    return SheetBody(
      title: _name,
      children: [
        for (final MapEntry(key: speaker, value: voice) in voiceOf.entries)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 12, 4),
            child: Row(
              children: [
                if (speaker == noSpeaker)
                  Icon(
                    Symbols.record_voice_over,
                    color: theme.colorScheme.onSurfaceVariant,
                  )
                else
                  SpeakerAvatar(session: session, speaker: speaker),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    speaker == noSpeaker
                        ? 'Voice'
                        : speakerLabel(session.speakerNames, speaker),
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
                const SizedBox(width: 12),
                PickerButton(
                  label: voice,
                  onPressed: () => _pickVoice(context, speaker, voice),
                ),
              ],
            ),
          ),
        if (error != null)
          line(error, theme.colorScheme.error)
        else if (old)
          line(
            changed
                ? 'The translation or the voices have changed.'
                : 'The speech can follow the subtitles more closely.',
            theme.colorScheme.onSurfaceVariant,
          ),
        if (unfinished && !(error?.contains(savedText) ?? false))
          line(savedText, theme.colorScheme.onSurfaceVariant),
        if (saved != null && saved.model != settings.voiceModel)
          line(
            'Continues with ${modelDisplayName(saved.model)}.',
            theme.colorScheme.onSurfaceVariant,
          ),
        if ((!made || old || unfinished) && passages.isNotEmpty)
          line(cost, theme.colorScheme.onSurfaceVariant),
        if (!made || old || unfinished)
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
            child: FilledButton(
              onPressed: passages.isEmpty
                  ? null
                  : () => _start(context, keepUnchanged: old),
              child: Text(
                unfinished
                    ? 'Continue'
                    : made
                    ? 'Update voice-over'
                    : 'Make voice-over',
              ),
            ),
          ),
        if (made || unfinished) ...[
          const SizedBox(height: 6),
          const SheetDivider(),
          if (unfinished)
            SheetOption(
              leading: const Icon(Symbols.restart_alt),
              title: 'Start over',
              destructive: true,
              onTap: () => _startOver(context, fullCost),
            )
          else
            SheetOption(
              leading: const Icon(Symbols.refresh),
              title: 'Regenerate',
              onTap: () => _regenerate(context, fullCost),
            ),
          if (made)
            SheetOption(
              leading: const Icon(Symbols.delete),
              title: 'Delete',
              destructive: true,
              onTap: () => _delete(context),
            ),
        ],
      ],
    );
  }
}

/// The voices of Gemini's voice library in the language [lang], to search
/// and pick from.
class _VoiceLibrary extends StatefulWidget {
  const _VoiceLibrary(this.session, this.lang, this.current);

  final Session session;
  final String lang;
  final String current;

  @override
  State<_VoiceLibrary> createState() => _VoiceLibraryState();
}

class _VoiceLibraryState extends State<_VoiceLibrary> {
  late Future<List<LibraryVoice>> _library = widget.session.voiceLibrary();
  String _query = '';
  final _folded = <String>{};

  /// Whether the voices under [gender] are listed. A search opens them all.
  bool _open(String gender) => _query.isNotEmpty || !_folded.contains(gender);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final language = widget.session.languages.resolve(widget.lang).name;
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Text('$language voices', style: theme.textTheme.titleLarge),
        ),
        Expanded(
          child: FutureBuilder(
            future: _library,
            builder: (context, snapshot) {
              if (snapshot.connectionState != .done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _message(
                  '${snapshot.error}',
                  color: theme.colorScheme.error,
                  retry: true,
                );
              }
              final all = voicesIn(snapshot.data!, widget.lang);
              return all.isEmpty
                  ? _message('No more $language voices')
                  : _list(all);
            },
          ),
        ),
      ],
    );
  }

  Widget _message(String text, {Color? color, bool retry = false}) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: .min,
        children: [
          Text(
            text,
            textAlign: .center,
            style: TextStyle(color: color),
          ),
          if (retry) ...[
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => setState(() {
                _library = widget.session.voiceLibrary();
              }),
              child: const Text('Try again'),
            ),
          ],
        ],
      ),
    ),
  );

  Widget _list(List<LibraryVoice> all) {
    final groups = byGender(
      [
        for (final voice in all)
          if ('${voice.name} ${voice.about}'.toLowerCase().contains(_query) ||
              voice.gender.toLowerCase().startsWith(_query))
            voice,
      ],
      genderOf: (voice) => voice.gender,
      nameOf: (voice) => voice.name,
    );
    final known = all.any((voice) => voice.gender.isNotEmpty);
    final rows = <Widget>[
      for (final MapEntry(key: gender, value: group) in groups.entries) ...[
        if (known)
          SheetFold(
            title: gender,
            open: _open(gender),
            onTap: () => setState(() => _toggle(_folded, gender)),
          ),
        if (_open(gender))
          for (final voice in group)
            SheetOption(
              title: voice.name,
              subtitle: voice.about.isEmpty ? null : voice.about,
              selected: voice.id == widget.current,
              onTap: () => Navigator.pop(context, voice.id),
            ),
      ],
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: TextField(
            decoration: InputDecoration(
              prefixIcon: const Icon(Symbols.search),
              hintText: all.length == 1
                  ? 'Search 1 voice'
                  : 'Search ${all.length} voices',
              border: const OutlineInputBorder(),
              isDense: true,
            ),
            onChanged: (q) => setState(() => _query = q.trim().toLowerCase()),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            itemCount: rows.length,
            itemBuilder: (context, i) => rows[i],
          ),
        ),
      ],
    );
  }
}
