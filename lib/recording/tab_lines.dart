import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../library/library.dart';
import '../on_screen_text/screen_text_editor.dart';
import 'line_actions.dart';
import 'note_editor.dart';
import 'recording_view.dart';
import 'transcript_view.dart';

/// The lines of the transcript or translation on [tab].
class TabLines extends StatelessWidget {
  const TabLines(this.view, this.recording, this.tab, {super.key});

  final RecordingView view;
  final Recording recording;
  final RecordingTab tab;

  @override
  Widget build(BuildContext context) {
    final session = view.session;
    final translated = tab == RecordingTab.translation;
    final cues = translated ? session.translatedCues : session.cues;
    final texts = view.textsOn(tab);
    if (cues.isEmpty && texts.isEmpty) {
      return NoLines(
        translated
            ? session.library.translationFile(
                recording.file,
                session.translationLang,
              )
            : session.library.sidecarFile(
                recording.file,
                Sidecar.transcriptSrt,
              ),
      );
    }
    final readings = translated
        ? session.translationFuriganaCues
        : session.furiganaCues;
    return TranscriptView(
      key: ValueKey('${recording.relPath}:${tab.noun}'),
      search: view.highlightOn(recording, tab),
      cues: cues,
      readings: session.settings.readings && readings.isNotEmpty
          ? readings
          : null,
      notes: session.notes,
      noteImage: session.noteImageOf,
      onPictureTap: (picture) => showPicture(context, picture),
      onNoteTap: (note) => editNote(context, session, existing: note),
      screenTexts: texts,
      shownTexts: session.shownTexts,
      onScreenTextTap: (text) => translated
          ? editTextTranslation(context, session, text)
          : editScreenText(context, session, existing: text),
      language: session.languages.resolve(
        translated ? session.translationLang : recording.lang,
      ),
      speakerNames: session.speakerNames,
      speakerOverrides: session.speakerOverrides,
      activeIndex: translated
          ? session.translationActiveIndex
          : session.activeIndex,
      onSeek: session.seekAndPlay,
      onLineLongPress: (cue, item) {
        if (view.selection != null) return view.toggleLine((cue, item));
        showLineActions(
          context,
          session,
          translation: translated ? session.translationLang : null,
          cue: cue,
          item: item,
          onSelect: () => view.select({(cue, item)}),
        );
      },
      onScrolledUnder: (under) => view.setScrolledUnder(tab, under),
      selected: view.selection,
      onLineTap: (cue, item) => view.toggleLine((cue, item)),
    );
  }
}

/// The text of a transcript or translation [file] without cues.
class NoLines extends StatelessWidget {
  const NoLines(this.file, {super.key});

  final File file;

  @override
  Widget build(BuildContext context) {
    final text = file.existsSync() ? file.readAsStringSync().trim() : '';
    if (text.isEmpty) return const TabMessage('No subtitles in this file');
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text(
          'No subtitles in this file. It reads:',
          style: theme.textTheme.bodyLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: theme.colorScheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(12),
          ),
          child: SelectableText(text, style: theme.textTheme.bodyMedium),
        ),
      ],
    );
  }
}

/// [text] in the middle of an empty tab.
class TabMessage extends StatelessWidget {
  const TabMessage(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          text,
          textAlign: .center,
          style: Theme.of(context).textTheme.bodyLarge
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}
