import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../editing/trim.dart';
import '../export/share_sheet.dart';
import '../library/library.dart';
import '../on_screen_text/on_screen_text_icon.dart';
import '../on_screen_text/on_screen_text_sheet.dart';
import '../speakers/speakers.dart';
import '../speakers/speakers_sheet.dart';
import '../subtitles/furigana_icon.dart';
import '../ui/crossed_icon.dart';
import '../subtitles/srt.dart';
import '../ui/action_strip.dart';
import '../ui/copy_text.dart';
import '../ui/menu.dart';
import '../voice_over/voice_over_sheet.dart';
import 'line_actions.dart';
import 'line_selection.dart';
import 'recording_view.dart';
import 'tab_dialogs.dart';
import 'translation_tab.dart';

/// The strip above [tab]'s content, with its actions or those for the selected
/// lines, and the [below] bars.
class TabStrip extends StatelessWidget {
  const TabStrip(
    this.view,
    this.recording,
    this.tab, {
    super.key,
    this.below = const [],
  });

  final RecordingView view;
  final Recording recording;
  final RecordingTab tab;
  final List<Widget> below;

  @override
  Widget build(BuildContext context) {
    final selection = view.selection;
    return selection != null && tab != RecordingTab.summary
        ? _selectionStrip(context, selection)
        : _strip(context);
  }

  Widget _strip(BuildContext context) {
    final session = view.session;
    final (cues, readings) = switch (tab) {
      .transcript => (session.cues, session.furiganaCues),
      .translation => (session.translatedCues, session.translationFuriganaCues),
      .summary => (const <Cue>[], const <Cue>[]),
    };
    final lines = allLines(cues).length;
    final furigana = session.settings.readings;
    final made = view.hasContent(recording, tab);
    return ActionStrip(
      scrolledUnder: view.isScrolledUnder(tab),
      below: below,
      info: lines == 0 ? null : '$lines ${lines == 1 ? 'line' : 'lines'}',
      actions: [
        if (tab != RecordingTab.transcript) _LanguageMenu(view, recording, tab),
        if (readings.isNotEmpty)
          IconButton(
            tooltip: furigana ? 'Hide furigana' : 'Show furigana',
            onPressed: () => session.settings.setReadings(!furigana),
            icon: CrossedIcon(off: !furigana, icon: const FuriganaIcon()),
          ),
        if (made && tab == RecordingTab.transcript)
          IconButton(
            tooltip: 'Speakers',
            onPressed: () =>
                showSpeakersSheet(context, session, onSelect: view.select),
            icon: const Icon(Symbols.record_voice_over),
          ),
        if (tab == RecordingTab.translation && lines > 0)
          _voiceOverButton(context),
        if (tab == RecordingTab.transcript && recording.isVideo)
          _onScreenTextButton(context),
        if (tab == RecordingTab.summary)
          if (session.summary case final summary?)
            IconButton(
              tooltip: 'Copy',
              onPressed: () =>
                  copyText(summary.trim(), notice: 'Copied the summary'),
              icon: const Icon(Symbols.content_copy),
            ),
        if (made) ...[
          IconButton(
            tooltip: 'Regenerate',
            onPressed: () => regenerate(context, view, recording, tab),
            icon: const Icon(Symbols.refresh),
          ),
          IconButton(
            tooltip: 'Delete',
            onPressed: session.recordingBusy(recording.relPath)
                ? null
                : () => deleteOutput(context, view, tab),
            icon: const Icon(Symbols.delete),
          ),
        ],
      ],
    );
  }

  Widget _onScreenTextButton(BuildContext context) {
    final session = view.session;
    final running = runningFindText(session, recording) != null;
    return IconButton(
      tooltip: 'On-screen text',
      color: !running && session.screenTexts.isNotEmpty
          ? Theme.of(context).colorScheme.primary
          : null,
      onPressed: running
          ? null
          : () => showOnScreenTextSheet(
              context,
              session,
              onSettings: view.onOpenSettings,
            ),
      icon: const OnScreenTextIcon(),
    );
  }

  Widget _voiceOverButton(BuildContext context) {
    final session = view.session;
    final lang = view.shownLang(tab);
    final running = runningVoiceOver(session, recording) != null;
    return IconButton(
      tooltip: 'Voice-over',
      onPressed: running
          ? null
          : () => showVoiceOverSheet(
              context,
              session,
              lang,
              onSettings: view.onOpenSettings,
            ),
      icon: Icon(
        Symbols.text_to_speech,
        color: !running && recording.voiceOvers.contains(lang)
            ? Theme.of(context).colorScheme.primary
            : null,
      ),
    );
  }

  /// The strip while lines are selected.
  Widget _selectionStrip(BuildContext context, Set<LineRef> selection) {
    final session = view.session;
    final cues = session.cues;
    final overrides = session.speakerOverrides;
    final speakers = {
      for (final line in selection) speakerOfLine(cues, overrides, line),
    }.length;
    return ActionStrip(
      scrolledUnder: view.isScrolledUnder(tab),
      below: below,
      leading: IconButton(
        tooltip: 'Stop selecting',
        icon: const Icon(Symbols.close),
        onPressed: view.clearSelection,
      ),
      info: '${selection.length} selected',
      actions: [
        if (linesAreConsecutive(cues, selection))
          IconButton(
            tooltip: 'Export',
            icon: const Icon(Symbols.ios_share),
            onPressed: () => _exportSelection(context),
          ),
        IconButton(
          tooltip: 'Change speaker',
          icon: const Icon(Symbols.swap_horiz),
          onPressed: () async {
            if (await changeSpeakerOf(context, session, view.selectedLines)) {
              view.clearSelection();
            }
          },
        ),
        IconButton(
          tooltip: 'Delete',
          icon: const Icon(Symbols.delete),
          onPressed: () async {
            if (await deleteLines(context, session, view.selectedLines)) {
              view.clearSelection();
            }
          },
        ),
        MenuButton(
          tooltip: 'Select',
          groups: [
            [
              menuEntry(
                Symbols.select_all,
                'Select all',
                () => view.select(allLines(cues).toSet()),
              ),
              menuEntry(
                Symbols.record_voice_over,
                speakers == 1
                    ? 'Select all from speaker'
                    : 'Select all from speakers',
                () => view.select(sameSpeakerLines(cues, overrides, selection)),
              ),
              menuEntry(
                Symbols.flip,
                'Invert selection',
                () => view.select(invertedLines(cues, selection)),
              ),
              menuEntry(
                Symbols.vertical_align_center,
                'Fill gaps',
                () => view.select(filledLines(cues, selection)),
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// Opens Export on the stretch from the first selected line to the last, with
  /// the tab's subtitles.
  Future<void> _exportSelection(BuildContext context) async {
    final session = view.session;
    final lines = view.selectedLines;
    final seconds = await session.durations.measure(recording);
    if (seconds == null || !context.mounted) return;
    final trim = TrimRange.lines(
      session.cues,
      lines.first.$1,
      lines.last.$1,
      TrimRange.whole(seconds).total,
    );
    await showShareSheet(
      context,
      session,
      recording,
      subtitles: view.subtitles,
      trim: trim.isWhole ? null : trim,
    );
  }
}

/// The [panel] that makes a translation or summary, under the menu of those
/// there already are.
class PanelWithMenu extends StatelessWidget {
  const PanelWithMenu(
    this.view,
    this.recording,
    this.tab,
    this.panel, {
    super.key,
  });

  final RecordingView view;
  final Recording recording;
  final RecordingTab tab;
  final Widget panel;

  @override
  Widget build(BuildContext context) => view.langsOn(recording, tab).isEmpty
      ? panel
      : Column(
          children: [
            ActionStrip(actions: [_LanguageMenu(view, recording, tab)]),
            Expanded(child: panel),
          ],
        );
}

/// Switches between the translations or summaries, or starts a new one.
class _LanguageMenu extends StatelessWidget {
  const _LanguageMenu(this.view, this.recording, this.tab);

  final RecordingView view;
  final Recording recording;
  final RecordingTab tab;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: '${tab.label} language',
    child: TextButton(
      onPressed: () => pickLanguageOn(context, view, recording, tab),
      style: TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.onSurface,
        padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
      ),
      child: Row(
        mainAxisSize: .min,
        children: [
          Text(view.session.languages.resolve(view.shownLang(tab)).name),
          const Icon(Symbols.arrow_drop_down),
        ],
      ),
    ),
  );
}
