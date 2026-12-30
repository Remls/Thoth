import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/prompts.dart';
import '../ai/provider_logo.dart';
import '../session.dart';
import '../settings/settings.dart';
import '../ui/progress_text.dart';
import '../ui/sheet.dart';

/// The icon for each [TranscriptionProvider].
const transcriptionIcons = <TranscriptionProvider, Widget>{
  .local: Icon(Symbols.smartphone),
  .gemini: ProviderLogo(.gemini),
};

/// Lets the user choose what transcribes [lang] when a local model can, and
/// says what comes with the local model, or that [lang] has none.
class TranscriberChoice extends StatelessWidget {
  const TranscriberChoice({
    super.key,
    required this.session,
    required this.lang,
    required this.value,
    required this.onChanged,
  });

  final Session session;
  final String lang;

  /// What the user chose, or null for the default in Settings.
  final TranscriptionProvider? value;
  final ValueChanged<TranscriptionProvider> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final provider = value ?? session.settings.transcriptionProvider;
    final offered = session.localModels.modelFor(lang) != null;
    final problem = session.untranscribable(lang);
    if (!offered && provider == .gemini && problem == null) {
      return const SizedBox.shrink();
    }
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        if (offered) ...[
          const SizedBox(height: 12),
          SegmentedButton<TranscriptionProvider>(
            showSelectedIcon: false,
            segments: [
              for (final provider in TranscriptionProvider.values)
                ButtonSegment(
                  value: provider,
                  label: Text(provider.label),
                  icon: transcriptionIcons[provider],
                ),
            ],
            selected: {provider},
            onSelectionChanged: (chosen) => onChanged(chosen.single),
          ),
        ],
        if (provider == .local || problem != null) ...[
          const SizedBox(height: 8),
          Text(
            problem ?? _note,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  /// The text under the choice while the local model is chosen and [lang] can
  /// be transcribed.
  String get _note {
    final language = session.languages.resolve(lang);
    final model = session.localModels.modelFor(lang);
    if (model == null) {
      return 'There is no local model for ${language.name}, so this will be '
          'transcribed with Gemini.';
    }
    final missing = hasReadings(language) ? 'speaker or furigana' : 'speaker';
    final download = session.localModels.has(model)
        ? ''
        : ' Downloads ${formatBytes(model.bytes)} first.';
    return 'This will be transcribed with the local model, without $missing '
        'support.$download';
  }
}

/// Asks what to transcribe with, starting from [current], where null is the
/// default in Settings. Resolves to null when dismissed.
Future<({TranscriptionProvider? provider})?> pickTranscriber(
  BuildContext context, {
  required TranscriptionProvider? current,
  required TranscriptionProvider followed,
}) => showSheet<({TranscriptionProvider? provider})>(
  context,
  builder: (context) => SheetBody(
    title: 'Transcribe with',
    children: [
      for (final provider in [null, ...TranscriptionProvider.values])
        SheetOption(
          leading: provider == null
              ? const Icon(Symbols.settings)
              : transcriptionIcons[provider],
          title: provider?.label ?? 'Use default',
          subtitle: provider == null ? followed.label : null,
          selected: provider == current,
          onTap: () => Navigator.pop(context, (provider: provider)),
        ),
    ],
  ),
);
