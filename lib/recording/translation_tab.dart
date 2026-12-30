import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/prompts.dart';
import '../ai/text_jobs.dart';
import '../jobs/job.dart';
import '../languages/language_picker.dart';
import '../languages/languages.dart';
import '../library/library.dart';
import '../on_screen_text/on_screen_text_icon.dart';
import '../on_screen_text/on_screen_text_sheet.dart';
import '../session.dart';
import '../subtitles/ruby.dart';
import '../ui/offer_bar.dart';
import '../voice_over/voice_over.dart';
import 'job_panel.dart';
import 'recording_view.dart';
import 'tab_dialogs.dart';
import 'tab_lines.dart';
import 'tab_strip.dart';

/// The running voice-over job for the translation shown, or null.
VoiceOverJob? runningVoiceOver(Session session, Recording recording) =>
    switch (session.jobFor(
      JobKind.voiceOver,
      recording.relPath,
      lang: session.translationLang,
    )) {
      final VoiceOverJob job when job.state == JobState.running => job,
      _ => null,
    };

class TranslationTab extends StatelessWidget {
  const TranslationTab(this.view, this.recording, {super.key});

  final RecordingView view;
  final Recording recording;

  static const _tab = RecordingTab.translation;

  @override
  Widget build(BuildContext context) {
    final job = view.jobOn(recording, _tab);
    final running = job?.state == JobState.running;
    final adding = running && job is TranslationJob && job.newTextsOnly
        ? job
        : null;
    if (!view.hasContent(recording, _tab) || running && adding == null) {
      return PanelWithMenu(view, recording, _tab, _panel(job));
    }
    final voiceOver = runningVoiceOver(view.session, recording);
    final finding = runningFindText(view.session, recording) != null;
    final untranslated = view.untranslatedTexts;
    return Column(
      children: [
        TabStrip(
          view,
          recording,
          _tab,
          below: [
            if (voiceOver != null) _VoiceOverBar(voiceOver),
            if (view.lacksTranscript(recording))
              OfferBar(
                icon: const Icon(Symbols.translate),
                text: 'The transcript is not translated yet',
                actions: [
                  TextButton(
                    onPressed: () => regenerate(context, view, recording, _tab),
                    child: const Text('Translate'),
                  ),
                ],
              )
            else if (adding != null)
              OfferBar(
                icon: const OnScreenTextIcon(),
                busy: true,
                text: 'Translating on-screen text…',
                actions: [
                  TextButton(
                    onPressed: adding.cancel,
                    child: const Text('Cancel'),
                  ),
                ],
              )
            else if (untranslated > 0 && !finding)
              OfferBar(
                icon: const OnScreenTextIcon(),
                text: untranslated == 1
                    ? '1 on-screen text is not translated'
                    : '$untranslated on-screen texts are not translated',
                actions: [
                  TextButton(
                    onPressed: () =>
                        view.start(recording, _tab, newTextsOnly: true),
                    child: const Text('Translate'),
                  ),
                ],
              ),
          ],
        ),
        Expanded(child: TabLines(view, recording, _tab)),
      ],
    );
  }

  Widget _panel(Job? job) {
    final target = view.session.languages.resolve(
      view.panelLang(recording, _tab),
    );
    final ready = recording.hasText;
    final englishFirst = ready && view.suggestsEnglish(recording, target.code);
    return JobPanel(
      icon: Symbols.translate,
      title: 'No translation yet',
      actionLabel: 'Translate',
      job: job,
      outputRtl: target.rtl,
      showOutput: (output) => stripRuby(splitScreenTexts(output).$1),
      note: !ready
          ? 'Transcribe this recording first'
          : englishFirst
          ? RecordingView.englishFirstNote
          : view.translatesTextsOnly(recording, target.code)
          ? RecordingView.textsOnlyNote
          : null,
      secondary: englishFirst
          ? (
              'English first',
              () => view.startFromPanel(recording, _tab, viaEnglish: true),
            )
          : null,
      options: ready ? _options(target) : null,
      onStart: ready ? () => view.startFromPanel(recording, _tab) : null,
    );
  }

  Widget _options(Language target) {
    final session = view.session;
    final draft = view.draftOf(recording);
    return Column(
      mainAxisSize: .min,
      children: [
        LanguageRow(
          label: 'Language',
          languages: session.languages,
          lookup: session.languageLookup,
          value: target.code,
          exclude: view.untranslatableLang(recording),
          running: session.runningLangs(JobKind.translate, recording.relPath),
          onChanged: session.showTranslation,
        ),
        const SizedBox(height: 16),
        InstructionsField(
          key: ValueKey(
            '${recording.relPath}:instructions:${draft.instructionsRound}',
          ),
          session: session,
          lang: target.code,
          initialText: draft.instructions,
          onChanged: (text) => draft.instructions = text,
        ),
      ],
    );
  }
}

class _VoiceOverBar extends StatelessWidget {
  const _VoiceOverBar(this.job);

  final VoiceOverJob job;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: job,
    builder: (context, _) => OfferBar(
      icon: const Icon(Symbols.text_to_speech),
      busy: true,
      progress: job.progress,
      text: job.isLimited
          ? 'Waiting for the request limit…'
          : 'Making a voice-over…',
      actions: [TextButton(onPressed: job.cancel, child: const Text('Cancel'))],
    ),
  );
}
