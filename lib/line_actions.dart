import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'confirm_dialog.dart';
import 'job.dart';
import 'font_runs.dart';
import 'languages.dart';
import 'library.dart';
import 'line_selection.dart';
import 'media_tools.dart';
import 'menu.dart';
import 'note_editor.dart';
import 'recording_meta.dart';
import 'ruby.dart';
import 'session.dart';
import 'sheet.dart';
import 'speaker_names.dart';
import 'srt.dart';
import 'theme.dart';
import 'transcript_edits.dart';
import 'transcript_view.dart';
import 'trim.dart';
import 'trim_screen.dart';

void _showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), persist: false));
}

int _ms(double seconds) => (seconds * 1000).round();

String _speakerLabel(Session session, String speaker) =>
    session.speakerNames[speaker] ?? 'Speaker $speaker';

/// Runs [change] on the open recording unless a job is rewriting its files.
void _edit(
  BuildContext context,
  Session session,
  void Function(TranscriptEditor editor) change,
) {
  if (session.recordingBusy(session.recording!.relPath)) {
    _showMessage(context, 'Wait for the running job to finish');
    return;
  }
  try {
    session.edit(change);
  } on LibraryException catch (e) {
    _showMessage(context, e.message);
  }
}

/// What the line sheet asks for.
sealed class _LineResult {
  const _LineResult();
}

class _Simple extends _LineResult {
  const _Simple(this.action);

  final _LineAction action;
}

/// Give the line to [to], over [scope].
class _NewSpeaker extends _LineResult {
  const _NewSpeaker(this.to, this.scope);

  final String to;
  final _Scope scope;
}

enum _LineAction {
  select,
  editText,
  changeTiming,
  renameSpeaker,
  addNote,
  delete,
}

/// The actions for line [item] of cue [cue] in the transcript, or in the
/// translation into [translation] when given. [onSelect] starts selecting
/// lines with this one.
Future<void> showLineActions(
  BuildContext context,
  Session session, {
  String? translation,
  required int cue,
  required int item,
  required VoidCallback onSelect,
}) async {
  final cues = translation == null ? session.cues : session.translatedCues;
  final line = cues[cue].items[item];
  final speaker = effectiveSpeaker(cues, session.speakerOverrides, cue, item);
  final language = session.languages.resolve(
    translation ?? session.recording!.lang,
  );
  final result = await showSheet<_LineResult>(
    context,
    builder: (context) => _LineSheet(
      session: session,
      text: line.text,
      rtl: lineIsRtl(line.text, rtl: language.rtl),
      language: language,
      start: cues[cue].start,
      end: cues[cue].end,
      speaker: speaker,
    ),
  );
  if (result == null || !context.mounted) return;
  switch (result) {
    case _NewSpeaker(:final to, :final scope):
      _edit(context, session, (e) {
        switch (scope) {
          case _Scope.line:
            e.setLineSpeaker(cue, item, to);
          case _Scope.onward:
            e.remapSpeakers({speaker!: to}, fromCue: cue, fromItem: item);
          case _Scope.swapOnward:
            e.remapSpeakers(
              {speaker!: to, to: speaker},
              fromCue: cue,
              fromItem: item,
            );
        }
      });
    case _Simple(:final action):
      switch (action) {
        case _LineAction.select:
          onSelect();
        case _LineAction.editText:
          await _editText(context, session, translation, cue, item, line.text);
        case _LineAction.changeTiming:
          await _changeTiming(context, session, translation, cue);
        case _LineAction.renameSpeaker:
          await renameSpeaker(context, session, speaker!);
        case _LineAction.addNote:
          await editNote(context, session, at: cues[cue].start);
        case _LineAction.delete:
          await deleteLines(context, session, [(cue, item)]);
      }
  }
}

/// Opens the trim screen on cue [cue] of the transcript, or of the
/// translation into [translation], and times the cue to what is picked.
Future<void> _changeTiming(
  BuildContext context,
  Session session,
  String? translation,
  int cue,
) async {
  final recording = session.recording!;
  final seconds =
      session.durations.of(recording) ??
      await FfmpegMediaTools().duration(recording.file);
  if (seconds == null || !context.mounted) return;
  final cues = translation == null ? session.cues : session.translatedCues;
  final total = TrimRange.whole(seconds).total;
  final picked = await Navigator.push<TrimRange>(
    context,
    MaterialPageRoute(
      builder: (_) => TrimScreen(
        file: recording.file,
        initial: TrimRange.lines(cues, cue, cue, total),
        tracks: [
          (
            name: translation == null ? 'Transcript' : 'Translation',
            lines: cues,
            language: session.languages.resolve(translation ?? recording.lang),
          ),
        ],
        media: FfmpegMediaTools(),
        player: session.player,
        picture: recording.isVideo,
        title: 'Change timing',
        done: 'Save',
        canPickWhole: false,
      ),
    ),
  );
  if (picked == null || !context.mounted) return;
  final clip = picked.clip;
  _edit(
    context,
    session,
    (e) => e.setCueTimes(cue, clip.start, clip.start + clip.length),
  );
}

/// The line sheet: a preview of the line and its actions, then, for a new
/// speaker, the speaker and how far the change runs. Pops with a
/// [_LineResult].
class _LineSheet extends StatefulWidget {
  const _LineSheet({
    required this.session,
    required this.text,
    required this.rtl,
    required this.language,
    required this.start,
    required this.end,
    required this.speaker,
  });

  final Session session;
  final String text;
  final bool rtl;

  /// The line's language, for its font.
  final Language language;
  final double start;
  final double end;
  final String? speaker;

  @override
  State<_LineSheet> createState() => _LineSheetState();
}

class _LineSheetState extends State<_LineSheet> {
  /// Which step shows: the actions, the speakers, or the scope for [_to].
  var _step = 0;
  String? _to;

  void _done(_LineResult result) => Navigator.pop(context, result);

  void _pick(String to) {
    final from = widget.speaker;
    if (from == null) {
      _done(_NewSpeaker(to, _Scope.line));
    } else if (to != from) {
      setState(() {
        _to = to;
        _step = 2;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final speaker = widget.speaker;
    switch (_step) {
      case 1:
        return SheetBody(
          title: 'Who says this line?',
          onBack: () => setState(() => _step = 0),
          children: _speakerOptions(
            session,
            current: speaker,
            onPick: _pick,
            allowNew: true,
          ),
        );
      case 2:
        final from = _speakerLabel(session, speaker!);
        final to = _speakerLabel(session, _to!);
        final exists = speakerLineCounts(
          session.cues,
          session.speakerOverrides,
        ).containsKey(_to);
        return SheetBody(
          title: 'Change $from to $to',
          onBack: () => setState(() => _step = 1),
          children: [
            SheetOption(
              title: 'Only this line',
              onTap: () => _done(_NewSpeaker(_to!, _Scope.line)),
            ),
            SheetOption(
              title: '$from\'s lines from here to the end',
              subtitle: 'Every line of $from from this one on becomes $to.',
              onTap: () => _done(_NewSpeaker(_to!, _Scope.onward)),
            ),
            if (exists)
              SheetOption(
                title: 'Swap the two from here to the end',
                subtitle:
                    'From this line on, $from becomes $to and $to becomes '
                    '$from.',
                onTap: () => _done(_NewSpeaker(_to!, _Scope.swapOnward)),
              ),
          ],
        );
    }
    void act(_LineAction action) => _done(_Simple(action));
    return SheetBody(
      header: _LinePreview(
        session: session,
        text: widget.text,
        rtl: widget.rtl,
        language: widget.language,
        start: widget.start,
        end: widget.end,
        speaker: speaker,
      ),
      children: [
        for (final row in [
          [
            (Symbols.edit, 'Edit text', () => act(_LineAction.editText)),
            (
              Symbols.record_voice_over,
              'Change speaker',
              () => setState(() => _step = 1),
            ),
            (Symbols.checklist, 'Select lines', () => act(_LineAction.select)),
          ],
          [
            (
              Symbols.timer,
              'Change timing',
              () => act(_LineAction.changeTiming),
            ),
            (
              Symbols.badge,
              'Rename speaker',
              speaker == null ? null : () => act(_LineAction.renameSpeaker),
            ),
            (Symbols.note_add, 'Add note', () => act(_LineAction.addNote)),
          ],
        ])
          Row(
            crossAxisAlignment: .start,
            children: [
              for (final action in row)
                Expanded(
                  child: SheetAction(
                    icon: action.$1,
                    label: action.$2,
                    onPressed: action.$3,
                  ),
                ),
            ],
          ),
        const SheetDivider(),
        SheetOption(
          leading: const Icon(Symbols.delete),
          title: 'Delete line',
          destructive: true,
          onTap: () => act(_LineAction.delete),
        ),
      ],
    );
  }
}

/// The line a sheet acts on: its speaker, time and text.
class _LinePreview extends StatelessWidget {
  const _LinePreview({
    required this.session,
    required this.text,
    required this.rtl,
    required this.language,
    required this.start,
    required this.end,
    required this.speaker,
  });

  final Session session;
  final String text;
  final bool rtl;

  /// The line's language, for its font.
  final Language language;
  final double start;
  final double end;
  final String? speaker;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final speaker = this.speaker;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Row(
            children: [
              if (speaker != null) ...[
                SpeakerAvatar(session: session, speaker: speaker, radius: 12),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _speakerLabel(session, speaker),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: speakerColor(speaker),
                    ),
                  ),
                ),
              ] else
                const Spacer(),
              Text(
                '${formatTimeExact(_ms(start))} to ${formatTimeExact(_ms(end))}',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text.rich(
            languageSpan(text, language),
            maxLines: 4,
            overflow: .ellipsis,
            textDirection: rtl ? .rtl : .ltr,
            style: theme.textTheme.bodyLarge,
          ),
        ],
      ),
    );
  }
}

/// A speaker's colored circle, with their name's first letter or their
/// number.
class SpeakerAvatar extends StatelessWidget {
  const SpeakerAvatar({
    super.key,
    required this.session,
    required this.speaker,
    this.radius = 18,
  });

  final Session session;
  final String speaker;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final color = speakerColor(speaker);
    final name = session.speakerNames[speaker]?.trim();
    final mark = name == null || name.isEmpty
        ? speaker
        : name.characters.first.toUpperCase();
    return CircleAvatar(
      radius: radius,
      backgroundColor: color,
      child: Text(
        mark,
        style: TextStyle(
          color: color.computeLuminance() > 0.5 ? Colors.black : Colors.white,
          fontSize: radius * 0.9,
          fontWeight: .w600,
        ),
      ),
    );
  }
}

/// Gives [lines], each a (cue, item) pair, to a speaker the user picks.
/// Resolves to whether anything changed.
Future<bool> changeSpeakerOf(
  BuildContext context,
  Session session,
  List<(int, int)> lines,
) async {
  final picked = await _pickSpeaker(
    context,
    session,
    title: lines.length == 1
        ? 'Who says this line?'
        : 'Who says these ${lines.length} lines?',
    allowNew: true,
  );
  if (picked == null || !context.mounted) return false;
  _edit(context, session, (e) => e.setLinesSpeaker(lines, picked));
  return true;
}

/// Deletes [lines], each a (cue, item) pair, from the transcript and every
/// translation after asking. Resolves to whether they were deleted.
Future<bool> deleteLines(
  BuildContext context,
  Session session,
  List<(int, int)> lines,
) async {
  final count = lines.length;
  final translations = session.recording!.translations.length;
  final matching = count == 1 ? 'line is' : 'lines are';
  final title = count == 1 ? 'Delete line' : 'Delete $count lines';
  final ok = await confirmAction(
    context,
    title: '$title?',
    action: 'Delete',
    destructive: true,
    body: switch (translations) {
      0 => 'This cannot be undone.',
      1 =>
        'The matching translation $matching deleted too. '
            'This cannot be undone.',
      _ =>
        'The matching $matching deleted from all $translations translations '
            'too. This cannot be undone.',
    },
  );
  if (!ok || !context.mounted) return false;
  _edit(context, session, (e) => e.deleteLines(lines));
  return true;
}

enum _Scope { line, onward, swapOnward }

Future<void> _editText(
  BuildContext context,
  Session session,
  String? translation,
  int cue,
  int item,
  String current,
) async {
  final language = session.languages.resolve(
    translation ?? session.recording!.lang,
  );
  final readings = translation == null
      ? session.furiganaCues
      : session.translationFuriganaCues;
  final hasReadings =
      cue < readings.length &&
      item < readings[cue].items.length &&
      withReadings(current, readings[cue].items[item].text) != null;
  final controller = TextEditingController(text: current);
  final text = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Edit text'),
      content: TextField(
        controller: controller,
        autofocus: true,
        minLines: 1,
        maxLines: 8,
        textDirection: language.rtl ? .rtl : .ltr,
        style: fontOf(language),
        decoration: InputDecoration(
          helperText: hasReadings
              ? "Saving removes this line's furigana."
              : null,
          helperMaxLines: 2,
        ),
      ),
      actions: [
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
  if (text == null || text == current || !context.mounted) return;
  _edit(
    context,
    session,
    (e) => e.setText(cue, item, text, translation: translation),
  );
}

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
  _edit(context, session, (e) => e.setSpeakerName(speaker, name));
}

/// [confidence] as the review sheet labels it.
String confidenceLabel(Confidence confidence) => switch (confidence) {
  Confidence.sure => 'Sure',
  Confidence.likely => 'Likely',
  Confidence.guess => 'Guess',
};

/// Starts asking a model for names for the open recording's unnamed
/// speakers, with a message when it cannot start, fails or finds none.
void suggestSpeakerNames(BuildContext context, Session session) {
  final messenger = ScaffoldMessenger.of(context);
  void show(String text) => messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), persist: false));
  final problem = session.startNameSuggestions();
  if (problem != null) return show(problem);
  final job = session.jobFor(JobKind.speakerNames, session.recording!.relPath);
  if (job is! SpeakerNamesJob) return;
  void ended() {
    if (job.state == JobState.running) return;
    job.removeListener(ended);
    if (job.state == JobState.failed) {
      show('Could not suggest names: ${job.error}');
    } else if (job.state == JobState.done && job.found.isEmpty) {
      show('No names found');
    }
  }

  job.addListener(ended);
}

/// Turns down the offer to suggest names for the open recording, saying
/// where to ask later.
void declineNameHint(BuildContext context, Session session) {
  session.hideNameHint();
  final color = Theme.of(context).colorScheme.onInverseSurface;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        persist: false,
        content: Text.rich(
          TextSpan(
            children: [
              const TextSpan(text: 'Suggest names later from the '),
              WidgetSpan(
                alignment: .middle,
                child: Icon(Symbols.record_voice_over, size: 18, color: color),
              ),
              const TextSpan(text: ' Speakers section'),
            ],
          ),
        ),
      ),
    );
}

/// The names a model suggested for the open recording's speakers, to tick
/// and use. Sure and likely names start ticked.
Future<void> reviewNameSuggestions(BuildContext context, Session session) {
  final suggestions = session.nameSuggestions;
  final speakers = suggestions.keys.toList()
    ..sort((a, b) => (int.tryParse(a) ?? 0).compareTo(int.tryParse(b) ?? 0));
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
                            if (session.recordingBusy(
                              session.recording!.relPath,
                            )) {
                              _showMessage(
                                context,
                                'Wait for the running job to finish',
                              );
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
  _edit(context, session, (e) => e.setSpeakerNames(names));
}

/// One sheet row per speaker of the open recording, leaving out [exclude],
/// with [current] ticked, and a row for a new speaker when [allowNew] is set.
List<Widget> _speakerOptions(
  Session session, {
  String? current,
  String? exclude,
  bool allowNew = false,
  required ValueChanged<String> onPick,
}) {
  final counts = speakerLineCounts(session.cues, session.speakerOverrides);
  final speakers = counts.keys.where((s) => s != exclude).toList();
  return [
    for (final s in speakers)
      SheetOption(
        leading: SpeakerAvatar(session: session, speaker: s),
        title: _speakerLabel(session, s),
        subtitle: '${counts[s]} ${counts[s] == 1 ? 'line' : 'lines'}',
        selected: s == current,
        onTap: () => onPick(s),
      ),
    if (allowNew) ...[
      const SheetDivider(),
      SheetOption(
        leading: const Icon(Symbols.add),
        title: 'New speaker',
        onTap: () => onPick(nextSpeakerId([...counts.keys, ?exclude])),
      ),
    ],
  ];
}

/// Lets the user choose one of the recording's speakers, or a new one when
/// [allowNew] is set. Resolves to the speaker id, or null when cancelled.
Future<String?> _pickSpeaker(
  BuildContext context,
  Session session, {
  required String title,
  String? current,
  String? exclude,
  bool allowNew = false,
}) {
  return showSheet<String>(
    context,
    builder: (context) => SheetBody(
      title: title,
      children: _speakerOptions(
        session,
        current: current,
        exclude: exclude,
        allowNew: allowNew,
        onPick: (s) => Navigator.pop(context, s),
      ),
    ),
  );
}

Future<bool> _confirm(BuildContext context, String title, String body) =>
    confirmAction(context, title: title, body: body, action: title);

Future<void> _swap(BuildContext context, Session session) async {
  final a = await _pickSpeaker(context, session, title: 'Swap which speaker?');
  if (a == null || !context.mounted) return;
  final b = await _pickSpeaker(
    context,
    session,
    title: 'Swap ${_speakerLabel(session, a)} with',
    exclude: a,
  );
  if (b == null || !context.mounted) return;
  final nameA = _speakerLabel(session, a);
  final nameB = _speakerLabel(session, b);
  final ok = await _confirm(
    context,
    'Swap speakers',
    'Every line of $nameA becomes $nameB, and every line of $nameB becomes '
        '$nameA.',
  );
  if (ok && context.mounted) {
    _edit(context, session, (e) => e.swapSpeakers(a, b));
  }
}

Future<void> _merge(BuildContext context, Session session) async {
  final from = await _pickSpeaker(
    context,
    session,
    title: 'Merge which speaker away?',
  );
  if (from == null || !context.mounted) return;
  final into = await _pickSpeaker(
    context,
    session,
    title: 'Merge ${_speakerLabel(session, from)} into',
    exclude: from,
  );
  if (into == null || !context.mounted) return;
  final ok = await _confirm(
    context,
    'Merge speakers',
    'Every line of ${_speakerLabel(session, from)} becomes '
        '${_speakerLabel(session, into)}.',
  );
  if (ok && context.mounted) {
    _edit(context, session, (e) => e.mergeSpeakers(from, into));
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
    _edit(context, session, (e) => e.resetSpeakerChanges());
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
                              _speakerLabel(session, speaker),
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
