import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../editing/trim.dart';
import '../editing/trim_screen.dart';
import '../languages/font_runs.dart';
import '../languages/languages.dart';
import '../session.dart';
import '../speakers/speaker_picker.dart';
import '../speakers/speakers.dart';
import '../speakers/speakers_sheet.dart';
import '../subtitles/edit_transcript.dart';
import '../subtitles/ruby.dart';
import '../ui/confirm_dialog.dart';
import '../ui/sheet.dart';
import '../ui/theme.dart';
import 'note_editor.dart';
import 'transcript_view.dart';

int _ms(double seconds) => (seconds * 1000).round();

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
  final speaker = speakerOfLine(cues, session.speakerOverrides, (cue, item));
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
      editTranscript(session, (e) {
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
  final seconds = await session.durations.measure(recording);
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
        media: session.media.fresh(),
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
  editTranscript(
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
          children: speakerOptions(
            session,
            current: speaker,
            onPick: _pick,
            allowNew: true,
          ),
        );
      case 2:
        final from = speakerLabel(session.speakerNames, speaker!);
        final to = speakerLabel(session.speakerNames, _to!);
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
                    speakerLabel(session.speakerNames, speaker),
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

/// Gives [lines], each a (cue, item) pair, to a speaker the user picks.
/// Resolves to whether anything changed.
Future<bool> changeSpeakerOf(
  BuildContext context,
  Session session,
  List<(int, int)> lines,
) async {
  final picked = await pickSpeaker(
    context,
    session,
    title: lines.length == 1
        ? 'Who says this line?'
        : 'Who says these ${lines.length} lines?',
    allowNew: true,
  );
  if (picked == null || !context.mounted) return false;
  editTranscript(session, (e) => e.setLinesSpeaker(lines, picked));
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
  editTranscript(session, (e) => e.deleteLines(lines));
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
  editTranscript(
    session,
    (e) => e.setText(cue, item, text, translation: translation),
  );
}
