import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../languages/font_runs.dart';
import '../languages/languages.dart';
import '../recording/line_selection.dart';
import '../session.dart';
import '../subtitles/edit_transcript.dart';
import '../subtitles/srt.dart';
import '../ui/confirm_dialog.dart';
import '../ui/menu.dart';
import '../ui/sheet.dart';
import 'name_suggestions.dart';
import 'speaker_picker.dart';
import 'speakers.dart';

/// Asks for a name for [speaker] in the open recording.
Future<void> renameSpeaker(
  BuildContext context,
  Session session,
  String speaker,
) async {
  final controller = TextEditingController(
    text: session.speakerNames[speaker] ?? '',
  );
  ActionChip chip(IconData icon, String label, String name) => ActionChip(
    avatar: Icon(icon),
    label: Text(label),
    onPressed: () => controller.value = TextEditingValue(
      text: name,
      selection: .collapsed(offset: name.length),
    ),
  );
  final chips = [
    if (session.suggestedNames[speaker] case final track?)
      chip(Symbols.graphic_eq, track, track),
    if (session.nameSuggestions[speaker] case final model?)
      chip(
        Symbols.auto_awesome,
        '${model.name}, ${confidenceLabel(model.confidence).toLowerCase()}',
        model.name,
      ),
  ];
  final name = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Rename Speaker $speaker'),
      content: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .start,
        children: [
          const Text('The name applies to this recording only.'),
          const SizedBox(height: 12),
          TextField(
            controller: controller,
            autofocus: true,
            textCapitalization: .words,
            decoration: const InputDecoration(labelText: 'Name'),
            onSubmitted: (value) => Navigator.pop(context, value),
          ),
          if (chips.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: chips),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, ''),
          child: const Text('Reset to default'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  if (name == null || !context.mounted) return;
  editTranscript(session, (e) => e.setSpeakerName(speaker, name));
}

Future<bool> _confirm(BuildContext context, String title, String body) =>
    confirmAction(context, title: title, body: body, action: title);

Future<void> _swap(BuildContext context, Session session) async {
  final a = await pickSpeaker(context, session, title: 'Swap which speaker?');
  if (a == null || !context.mounted) return;
  final b = await pickSpeaker(
    context,
    session,
    title: 'Swap ${speakerLabel(session.speakerNames, a)} with',
    exclude: a,
  );
  if (b == null || !context.mounted) return;
  final nameA = speakerLabel(session.speakerNames, a);
  final nameB = speakerLabel(session.speakerNames, b);
  final ok = await _confirm(
    context,
    'Swap speakers',
    'Every line of $nameA becomes $nameB, and every line of $nameB becomes '
        '$nameA.',
  );
  if (ok && context.mounted) {
    editTranscript(session, (e) => e.swapSpeakers(a, b));
  }
}

Future<void> _merge(BuildContext context, Session session) async {
  final from = await pickSpeaker(
    context,
    session,
    title: 'Merge which speaker?',
  );
  if (from == null || !context.mounted) return;
  final into = await pickSpeaker(
    context,
    session,
    title: 'Merge ${speakerLabel(session.speakerNames, from)} into',
    exclude: from,
  );
  if (into == null || !context.mounted) return;
  final ok = await _confirm(
    context,
    'Merge speakers',
    'Every line of ${speakerLabel(session.speakerNames, from)} becomes '
        '${speakerLabel(session.speakerNames, into)}.',
  );
  if (ok && context.mounted) {
    editTranscript(session, (e) => e.mergeSpeakers(from, into));
  }
}

Future<void> _reset(BuildContext context, Session session) async {
  final count = session.speakerOverrides.length;
  final ok = await _confirm(
    context,
    'Reset speaker changes',
    '$count ${count == 1 ? 'line goes' : 'lines go'} back to the speaker the '
        'transcript gave. Names are kept.',
  );
  if (ok && context.mounted) {
    editTranscript(session, (e) => e.resetSpeakerChanges());
  }
}

/// The open recording's speakers with their line counts and first lines, and
/// the actions that apply to the whole recording. Tapping a speaker plays
/// from their first line. [onSelect] gets a speaker's lines when the user
/// selects them all.
Future<void> showSpeakersSheet(
  BuildContext context,
  Session session, {
  required ValueChanged<Set<LineRef>> onSelect,
}) {
  return showSheet<void>(
    context,
    builder: (sheetContext) => ListenableBuilder(
      listenable: session,
      builder: (sheetContext, _) {
        final counts = speakerLineCounts(
          session.cues,
          session.speakerOverrides,
        );
        final firsts = firstSpeakerLines(
          session.cues,
          session.speakerOverrides,
        );
        final several = counts.length > 1;
        final changed = session.speakerOverrides.isNotEmpty;
        final language = session.languages.resolve(session.recording!.lang);
        return SheetBody(
          title: 'Speakers',
          children: [
            for (final MapEntry(key: speaker, value: lines) in counts.entries)
              _SpeakerRow(
                session: session,
                speaker: speaker,
                lines: lines,
                first: firsts[speaker]!,
                language: language,
                onPlay: (line) {
                  Navigator.pop(sheetContext);
                  session.seekAndPlay(session.cues[line.$1].start);
                },
                onRename: () => renameSpeaker(context, session, speaker),
                onSelect: (line) {
                  Navigator.pop(sheetContext);
                  onSelect(
                    sameSpeakerLines(session.cues, session.speakerOverrides, {
                      line,
                    }),
                  );
                },
              ),
            if (several || changed || session.speakersToName.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (session.nameSuggestions.isNotEmpty)
                      FilledButton.tonalIcon(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          reviewNameSuggestions(context, session);
                        },
                        icon: const Icon(Symbols.auto_awesome),
                        label: const Text('Review names'),
                      )
                    else if (session.speakersToName.isNotEmpty)
                      FilledButton.tonalIcon(
                        onPressed:
                            session.recordingBusy(session.recording!.relPath)
                            ? null
                            : () {
                                Navigator.pop(sheetContext);
                                suggestSpeakerNames(context, session);
                              },
                        icon: const Icon(Symbols.auto_awesome),
                        label: const Text('Suggest names'),
                      ),
                    if (session.suggestedNames.isNotEmpty)
                      FilledButton.tonalIcon(
                        onPressed: () => useTrackNames(context, session),
                        icon: const Icon(Symbols.graphic_eq),
                        label: const Text('Use track names'),
                      ),
                    if (several) ...[
                      FilledButton.tonalIcon(
                        onPressed: () => _swap(context, session),
                        icon: const Icon(Symbols.swap_horiz),
                        label: const Text('Swap'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => _merge(context, session),
                        icon: const Icon(Symbols.merge),
                        label: const Text('Merge'),
                      ),
                    ],
                    if (changed)
                      FilledButton.tonalIcon(
                        onPressed: () => _reset(context, session),
                        icon: const Icon(Symbols.restart_alt),
                        label: const Text('Reset changes'),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );
}

/// A row of the speakers sheet: [speaker]'s name, how many [lines] they
/// have, and the time and text of their [first] line, in the transcript's
/// [language].
class _SpeakerRow extends StatelessWidget {
  const _SpeakerRow({
    required this.session,
    required this.speaker,
    required this.lines,
    required this.first,
    required this.language,
    required this.onPlay,
    required this.onRename,
    required this.onSelect,
  });

  final Session session;
  final String speaker;
  final int lines;
  final LineRef first;
  final Language language;
  final ValueChanged<LineRef> onPlay;
  final VoidCallback onRename;
  final ValueChanged<LineRef> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final cue = session.cues[first.$1];
    final text = cue.items[first.$2].text;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Material(
        type: .transparency,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: .antiAlias,
        child: InkWell(
          onTap: () => onPlay(first),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
            child: Row(
              children: [
                SpeakerAvatar(session: session, speaker: speaker),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    mainAxisSize: .min,
                    crossAxisAlignment: .start,
                    children: [
                      Row(
                        crossAxisAlignment: .baseline,
                        textBaseline: .alphabetic,
                        children: [
                          Expanded(
                            child: Text(
                              speakerLabel(session.speakerNames, speaker),
                              maxLines: 1,
                              overflow: .ellipsis,
                              style: theme.textTheme.bodyLarge,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '$lines ${lines == 1 ? 'line' : 'lines'}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: muted,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        crossAxisAlignment: .baseline,
                        textBaseline: .alphabetic,
                        children: [
                          Text(
                            formatClock(cue.start),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: muted,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text.rich(
                              languageSpan(text, language),
                              maxLines: 1,
                              overflow: .ellipsis,
                              textAlign: .left,
                              textDirection: lineIsRtl(text, rtl: language.rtl)
                                  ? .rtl
                                  : .ltr,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                MenuButton(
                  tooltip: 'Speaker actions',
                  groups: [
                    [
                      menuEntry(Symbols.edit, 'Rename', onRename),
                      menuEntry(
                        Symbols.checklist,
                        lines == 1
                            ? 'Select their line'
                            : 'Select all $lines lines',
                        () => onSelect(first),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
