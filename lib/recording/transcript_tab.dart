import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../jobs/job.dart';
import '../languages/language_editor.dart';
import '../languages/language_picker.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../session.dart';
import '../speakers/name_suggestions.dart';
import '../speakers/speakers.dart';
import '../subtitles/ruby.dart';
import '../transcription/transcriber_choice.dart';
import '../transcription/transcription_job.dart';
import '../ui/offer_bar.dart';
import 'context_field.dart';
import 'job_panel.dart';
import 'recording_view.dart';
import 'tab_dialogs.dart';
import 'tab_lines.dart';
import 'tab_strip.dart';

/// [recording]'s transcript, or the panel that makes one.
class TranscriptTab extends StatelessWidget {
  const TranscriptTab(this.view, this.recording, {super.key});

  final RecordingView view;
  final Recording recording;

  static const _tab = RecordingTab.transcript;

  @override
  Widget build(BuildContext context) {
    final session = view.session;
    final job = view.jobOn(recording, _tab);
    final language = session.languages.resolve(recording.lang);
    if (!recording.hasTranscript || job?.state == JobState.running) {
      return JobPanel(
        icon: Symbols.subject,
        title: 'No transcript yet',
        actionLabel: 'Transcribe',
        job: job,
        outputRtl: job is TranscriptionJob ? job.language.rtl : language.rtl,
        showOutput: stripRuby,
        options: _options(),
        onStart: () => view.start(
          recording,
          _tab,
          provider: view.draftOf(recording).transcribeWith,
        ),
      );
    }
    return Column(
      children: [
        TabStrip(
          view,
          recording,
          _tab,
          below: [
            _SpeakerBar(session, recording),
            if (!session.languages.contains(recording.lang))
              _UnknownLanguageBar(
                language: language,
                onAdd: () => showLanguageEditor(
                  context,
                  session.languages,
                  session.languageLookup,
                  code: recording.lang,
                ),
              ),
          ],
        ),
        Expanded(child: TabLines(view, recording, _tab)),
      ],
    );
  }

  Widget _options() {
    final session = view.session;
    final draft = view.draftOf(recording);
    final lang = view.transcribeLang(recording);
    return Column(
      mainAxisSize: .min,
      children: [
        LanguageRow(
          label: 'Language',
          languages: session.languages,
          lookup: session.languageLookup,
          value: lang,
          onChanged: (code) =>
              view.editDraft(recording, (draft) => draft.transcribeLang = code),
        ),
        TranscriberChoice(
          session: session,
          lang: lang,
          value: draft.transcribeWith,
          onChanged: (provider) => view.editDraft(
            recording,
            (draft) => draft.transcribeWith = provider,
          ),
        ),
        const SizedBox(height: 16),
        ContextField(
          key: ValueKey('${recording.relPath}:context'),
          initialText: draft.note,
          onChanged: (text) => draft.note = text,
          notesLink: languageNotesLink(session, lang, 'transcript'),
        ),
      ],
    );
  }
}

/// The bar about [recording]'s speaker names: track names to use, or names a
/// model can suggest, is suggesting or has suggested. Empty when there is
/// nothing to offer.
class _SpeakerBar extends StatelessWidget {
  const _SpeakerBar(this.session, this.recording);

  final Session session;
  final Recording recording;

  @override
  Widget build(BuildContext context) {
    final tracks = session.suggestedNames;
    if (tracks.isNotEmpty && !session.trackNamesHidden) {
      return OfferBar(
        icon: Symbols.graphic_eq,
        accent: true,
        text: 'Track names found: ${_ordered(tracks)}',
        actions: [
          TextButton(
            onPressed: () => useTrackNames(context, session),
            child: const Text('Use'),
          ),
        ],
        onClose: session.hideTrackNames,
      );
    }
    final job = session.jobFor(JobKind.speakerNames, recording.relPath);
    if (job != null && job.state == JobState.running) {
      return OfferBar(
        icon: Symbols.auto_awesome,
        busy: true,
        text: 'Suggesting names…',
        actions: [
          TextButton(onPressed: job.cancel, child: const Text('Cancel')),
        ],
      );
    }
    final suggestions = session.nameSuggestions;
    if (suggestions.isNotEmpty) {
      final names = suggestions.map((id, s) => MapEntry(id, s.name));
      return OfferBar(
        icon: Symbols.auto_awesome,
        accent: true,
        text: 'Names suggested: ${_ordered(names)}',
        actions: [
          TextButton(
            onPressed: () => reviewNameSuggestions(context, session),
            child: const Text('Review'),
          ),
        ],
        onClose: session.dismissNameSuggestions,
      );
    }
    final count = session.speakersToName.length;
    if (count >= 2 && !session.nameHintHidden) {
      return OfferBar(
        icon: Symbols.auto_awesome,
        text: 'Suggest names for the $count speakers?',
        actions: [
          TextButton(
            onPressed: () => declineNameHint(context, session),
            child: const Text('No'),
          ),
          TextButton(
            onPressed: () => suggestSpeakerNames(context, session),
            child: const Text('Yes'),
          ),
        ],
      );
    }
    return const SizedBox.shrink();
  }
}

/// The values of [bySpeaker] in speaker number order.
String _ordered(Map<String, String> bySpeaker) => [
  for (final id in bySpeaker.keys.toList()..sort(compareSpeakers))
    bySpeaker[id]!,
].join(', ');

/// Says that the open recording's language is missing from the list, and
/// offers to add it.
class _UnknownLanguageBar extends StatelessWidget {
  const _UnknownLanguageBar({required this.language, required this.onAdd});

  final Language language;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.secondaryContainer,
      child: InkWell(
        onTap: onAdd,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Row(
            children: [
              Icon(
                Symbols.translate,
                size: 18,
                color: theme.colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  language.name,
                  style: TextStyle(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
              TextButton(onPressed: onAdd, child: const Text('Add')),
            ],
          ),
        ),
      ),
    );
  }
}
