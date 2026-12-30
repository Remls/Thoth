import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../jobs/job.dart';
import '../library/recording_meta.dart';
import '../session.dart';
import '../subtitles/edit_transcript.dart';
import '../subtitles/srt.dart';
import '../ui/notice.dart';
import '../ui/sheet.dart';
import 'speaker_names.dart';
import 'speaker_picker.dart';
import 'speakers.dart';

/// [confidence] as the review sheet labels it.
String confidenceLabel(Confidence confidence) => switch (confidence) {
  Confidence.sure => 'Sure',
  Confidence.likely => 'Likely',
  Confidence.guess => 'Guess',
};

/// Starts asking a model for names for the open recording's unnamed
/// speakers, with a message when it cannot start, fails or finds none.
void suggestSpeakerNames(BuildContext context, Session session) {
  final problem = session.startNameSuggestions();
  if (problem != null) return showNotice(problem);
  final job = session.jobFor(JobKind.speakerNames, session.recording!.relPath);
  if (job is! SpeakerNamesJob) return;
  void ended() {
    if (job.state == JobState.running) return;
    job.removeListener(ended);
    if (job.state == JobState.failed) {
      showFailure('Could not suggest names', detail: job.error);
    } else if (job.state == JobState.done && job.found.isEmpty) {
      showNotice('No names found');
    }
  }

  job.addListener(ended);
}

/// Turns down the offer to suggest names for the open recording, saying
/// where to ask later.
void declineNameHint(BuildContext context, Session session) {
  session.hideNameHint();
  final color = Theme.of(context).colorScheme.onInverseSurface;
  showNotice(
    'Suggest names later from the Speakers section',
    rich: TextSpan(
      children: [
        const TextSpan(text: 'Suggest names later from the '),
        WidgetSpan(
          alignment: .middle,
          child: Icon(Symbols.record_voice_over, size: 18, color: color),
        ),
        const TextSpan(text: ' Speakers section'),
      ],
    ),
  );
}

/// The names a model suggested for the open recording's speakers, to tick
/// and use. Sure and likely names start ticked.
Future<void> reviewNameSuggestions(BuildContext context, Session session) {
  final suggestions = session.nameSuggestions;
  final speakers = suggestions.keys.toList()..sort(compareSpeakers);
  final ticked = {
    for (final s in speakers)
      if (suggestions[s]!.confidence != Confidence.guess) s,
  };
  return showSheet<void>(
    context,
    builder: (sheetContext) => StatefulBuilder(
      builder: (sheetContext, setState) {
        return SheetBody(
          title: 'Suggested names',
          children: [
            for (final s in speakers)
              _SuggestionRow(
                session: session,
                speaker: s,
                suggestion: suggestions[s]!,
                ticked: ticked.contains(s),
                onChanged: (on) =>
                    setState(() => on ? ticked.add(s) : ticked.remove(s)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: Row(
                mainAxisAlignment: .end,
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      session.dismissNameSuggestions();
                    },
                    child: const Text('Dismiss'),
                  ),
                  FilledButton(
                    onPressed: ticked.isEmpty
                        ? null
                        : () {
                            Navigator.pop(sheetContext);
                            if (blockedByJob(
                              session.recordingBusy(session.recording!.relPath),
                            )) {
                              return;
                            }
                            session.useNameSuggestions({
                              for (final s in ticked) s: suggestions[s]!.name,
                            });
                          },
                    child: Text(
                      ticked.length == 1
                          ? 'Use 1 name'
                          : 'Use ${ticked.length} names',
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
          ],
        );
      },
    ),
  );
}

class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({
    required this.session,
    required this.speaker,
    required this.suggestion,
    required this.ticked,
    required this.onChanged,
  });

  final Session session;
  final String speaker;
  final NameSuggestion suggestion;
  final bool ticked;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final (background, foreground) = switch (suggestion.confidence) {
      Confidence.sure => (colors.primaryContainer, colors.onPrimaryContainer),
      Confidence.likely => (
        colors.tertiaryContainer,
        colors.onTertiaryContainer,
      ),
      Confidence.guess => (
        colors.surfaceContainerHighest,
        colors.onSurfaceVariant,
      ),
    };
    final time = suggestion.time;
    final reason = [
      if (suggestion.reason.isNotEmpty) suggestion.reason,
      if (time != null) 'At ${formatClock(time)}.',
    ].join(' ');
    return InkWell(
      onTap: () => onChanged(!ticked),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 24, 8),
        child: Row(
          crossAxisAlignment: .start,
          children: [
            Checkbox(value: ticked, onChanged: (on) => onChanged(on ?? false)),
            const SizedBox(width: 4),
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SpeakerAvatar(session: session, speaker: speaker),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Column(
                  crossAxisAlignment: .start,
                  children: [
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: .center,
                      children: [
                        Text(
                          suggestion.name,
                          style: theme.textTheme.titleMedium,
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            color: background,
                            borderRadius: .circular(8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            child: Text(
                              confidenceLabel(suggestion.confidence),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: foreground,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (reason.isNotEmpty)
                      Text(
                        reason,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Names every unnamed speaker of the open recording after the track they
/// talk over.
void useTrackNames(BuildContext context, Session session) {
  final names = session.suggestedNames;
  editTranscript(session, (e) => e.setSpeakerNames(names));
}
