import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../languages/language_picker.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../on_screen_text/on_screen_text_sheet.dart';
import '../session.dart';
import '../settings/settings.dart';
import '../transcription/transcriber_choice.dart';
import '../ui/confirm_dialog.dart';
import '../ui/sheet.dart';
import 'context_field.dart';
import 'recording_view.dart';

/// A link to [lang]'s notes, or null when [lang] is not on the language list.
LanguageNotesLink? languageNotesLink(
  Session session,
  String? lang,
  String noun,
) => lang == null || !session.languages.contains(lang)
    ? null
    : LanguageNotesLink(
        languages: session.languages,
        lookup: session.languageLookup,
        language: session.languages.resolve(lang),
        noun: noun,
      );

/// The instructions for one translation into [lang], which are not saved.
class InstructionsField extends StatelessWidget {
  const InstructionsField({
    super.key,
    required this.session,
    required this.lang,
    required this.initialText,
    required this.onChanged,
  });

  final Session session;
  final String? lang;
  final String initialText;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => ContextField(
    initialText: initialText,
    onChanged: onChanged,
    label: 'Instructions (optional)',
    hint: 'Terms and how to translate them',
    notesLink: languageNotesLink(session, lang, 'translation'),
  );
}

/// Asks whether to make what [tab] shows, again if there is one, and with what,
/// then starts it.
Future<void> regenerate(
  BuildContext context,
  RecordingView view,
  Recording recording,
  RecordingTab tab,
) async {
  final session = view.session;
  final languages = session.languages;
  var lang = languages.contains(recording.lang)
      ? recording.lang
      : pickerLanguage(languages, session.transcribeLang) ??
            session.transcribeLang;
  TranscriptionProvider? provider;
  var note = session.library.contextOf(recording.file);
  var instructions = '';
  var findText = false;
  final first = !view.hasContent(recording, tab);
  final confirmed = await confirmWithOptions(
    context,
    title: first
        ? 'New ${view.nounOf(tab)}'
        : 'Regenerate ${view.nounOf(tab)}?',
    body: first
        ? null
        : 'The current ${view.nounOf(tab)} is replaced when the new one '
              'finishes.',
    action: first ? 'Start' : 'Regenerate',
    options: switch (tab) {
      .summary => null,
      .translation => InstructionsField(
        session: session,
        lang: view.shownLang(tab),
        initialText: '',
        onChanged: (text) => instructions = text,
      ),
      .transcript => StatefulBuilder(
        builder: (context, setDialogState) => Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            LanguageRow(
              label: 'Language',
              languages: languages,
              lookup: session.languageLookup,
              value: lang,
              onChanged: (code) => setDialogState(() => lang = code),
            ),
            TranscriberChoice(
              session: session,
              lang: lang,
              value: provider,
              onChanged: (chosen) => setDialogState(() => provider = chosen),
            ),
            const SizedBox(height: 16),
            ContextField(
              initialText: note,
              onChanged: (text) => note = text,
              notesLink: languageNotesLink(session, lang, 'transcript'),
            ),
            if (recording.isVideo && !recording.hasScreenText) ...[
              const SizedBox(height: 8),
              FindTextSwitch(
                session: session,
                value: findText,
                onChanged: (on) => setDialogState(() => findText = on),
              ),
            ],
          ],
        ),
      ),
    },
  );
  if (!confirmed) return;
  view.start(
    recording,
    tab,
    lang: lang,
    provider: provider,
    note: note,
    findText: findText,
    instructions: instructions,
  );
}

/// Asks before it deletes what [tab] shows.
Future<void> deleteOutput(
  BuildContext context,
  RecordingView view,
  RecordingTab tab,
) async {
  final delete = await confirmAction(
    context,
    title: 'Delete the ${view.nounOf(tab)}?',
    body: 'This cannot be undone.',
    action: 'Delete',
    destructive: true,
  );
  if (!delete || !context.mounted) return;
  view.session.deleteOutput(
    tab.kind,
    lang: tab == RecordingTab.transcript ? null : view.shownLang(tab),
  );
}

/// Asks which translation or summary to show, or to start a new one.
Future<void> pickLanguageOn(
  BuildContext context,
  RecordingView view,
  Recording recording,
  RecordingTab tab,
) async {
  const newOne = '';
  final languages = view.session.languages;
  final shown = view.shownLang(tab);
  final code = await showSheet<String>(
    context,
    builder: (context) => SheetBody(
      title: '${tab.label} language',
      children: [
        for (final code in languages.sorted(view.langsOn(recording, tab)))
          SheetOption(
            title: languages.resolve(code).name,
            selected: code == shown,
            onTap: () => Navigator.pop(context, code),
          ),
        const SheetDivider(),
        SheetOption(
          leading: const Icon(Symbols.add),
          title: 'New ${tab.noun}…',
          onTap: () => Navigator.pop(context, newOne),
        ),
      ],
    ),
  );
  if (code == null || !context.mounted) return;
  if (code == newOne) {
    await _newInLanguage(context, view, recording, tab);
  } else {
    view.show(tab, code);
  }
}

/// Asks for a language that is not taken, then starts a translation or summary
/// in it.
Future<void> _newInLanguage(
  BuildContext context,
  RecordingView view,
  Recording recording,
  RecordingTab tab,
) async {
  final choice = await showDialog<_NewOutput>(
    context: context,
    builder: (_) => _NewOutputDialog(view, recording, tab),
  );
  if (choice == null) return;
  view.start(
    recording,
    tab,
    into: choice.lang,
    viaEnglish: choice.viaEnglish,
    instructions: choice.instructions,
  );
}

typedef _NewOutput = ({String lang, bool viaEnglish, String instructions});

/// Asks for the language of a new translation or summary.
class _NewOutputDialog extends StatefulWidget {
  const _NewOutputDialog(this.view, this.recording, this.tab);

  final RecordingView view;
  final Recording recording;
  final RecordingTab tab;

  @override
  State<_NewOutputDialog> createState() => _NewOutputDialogState();
}

class _NewOutputDialogState extends State<_NewOutputDialog> {
  late String? _lang = widget.view.newLang(widget.recording, widget.tab);
  bool _viaEnglish = false;
  String _instructions = '';

  @override
  Widget build(BuildContext context) {
    final view = widget.view;
    final session = view.session;
    final recording = widget.recording;
    final tab = widget.tab;
    final summary = tab == RecordingTab.summary;
    final lang = _lang;
    final englishFirst =
        !summary && lang != null && view.suggestsEnglish(recording, lang);
    final note = summary && lang != null
        ? view.summaryNote(recording, lang)
        : englishFirst
        ? RecordingView.englishFirstNote
        : !summary && lang != null && view.translatesTextsOnly(recording, lang)
        ? RecordingView.textsOnlyNote
        : null;
    return AlertDialog(
      title: Text('New ${tab.noun}'),
      content: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .start,
        children: [
          LanguageRow(
            label: 'Language',
            languages: session.languages,
            lookup: session.languageLookup,
            value: lang,
            exclude: view.takenLangs(recording, tab),
            onChanged: (code) => setState(() => _lang = code),
          ),
          if (note != null) ...[const SizedBox(height: 12), Text(note)],
          if (englishFirst) ...[
            const SizedBox(height: 4),
            CheckboxListTile(
              value: _viaEnglish,
              onChanged: (value) =>
                  setState(() => _viaEnglish = value ?? false),
              title: const Text('Translate to English first'),
              controlAffinity: .leading,
              contentPadding: EdgeInsets.zero,
            ),
          ],
          if (!summary) ...[
            const SizedBox(height: 16),
            InstructionsField(
              session: session,
              lang: lang,
              initialText: _instructions,
              onChanged: (text) => _instructions = text,
            ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: lang == null
              ? null
              : () => Navigator.pop<_NewOutput>(context, (
                  lang: lang,
                  viaEnglish: englishFirst && _viaEnglish,
                  instructions: _instructions,
                )),
          child: Text(summary ? 'Summarize' : 'Translate'),
        ),
      ],
    );
  }
}
