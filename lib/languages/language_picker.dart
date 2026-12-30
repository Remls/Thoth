import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../importing/import_plan.dart';
import '../ui/sheet.dart';
import 'language_editor.dart';
import 'language_lookup.dart';
import 'languages.dart';

/// Asks for a language from [languages], leaving out [exclude], with
/// [current] ticked and those in [running] marked as having a job running,
/// in a sheet that can also add a language. [followed], when given, is the
/// name of the default language, offered first as [settingsLang]. Resolves
/// to the code, or null when cancelled.
Future<String?> pickLanguage(
  BuildContext context,
  LanguageList languages,
  LanguageLookup lookup, {
  String? current,
  Set<String> exclude = const {},
  Set<String> running = const {},
  String? followed,
}) async {
  const add = '';
  final code = await showSheet<String>(
    context,
    builder: (context) => SheetBody(
      title: 'Language',
      children: [
        if (followed != null)
          SheetOption(
            title: 'Use default',
            subtitle: followed,
            selected: current == settingsLang,
            onTap: () => Navigator.pop(context, settingsLang),
          ),
        for (final l in sortedLanguages(languages.all))
          if (!exclude.contains(l.code))
            SheetOption(
              title: l.name,
              subtitle: l.script,
              selected: l.code == current,
              trailing: running.contains(l.code)
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: () => Navigator.pop(context, l.code),
            ),
        const SheetDivider(),
        SheetOption(
          leading: const Icon(Symbols.add),
          title: 'Add language…',
          onTap: () => Navigator.pop(context, add),
        ),
      ],
    ),
  );
  if (code == null || !context.mounted) return null;
  if (code != add) return code;
  return (await showLanguageEditor(context, languages, lookup))?.code;
}

/// Picks a code from [languages], leaving out [exclude], in a sheet that
/// can also add a language. Languages in [running] are marked as having a
/// job running.
class LanguageDropdown extends StatelessWidget {
  const LanguageDropdown({
    super.key,
    required this.languages,
    required this.lookup,
    required this.value,
    required this.onChanged,
    this.exclude = const {},
    this.running = const {},
  });

  final LanguageList languages;
  final LanguageLookup lookup;

  /// The chosen code, or null for none.
  final String? value;
  final ValueChanged<String> onChanged;
  final Set<String> exclude;
  final Set<String> running;

  Future<void> _pick(BuildContext context, String? current) async {
    final code = await pickLanguage(
      context,
      languages,
      lookup,
      current: current,
      exclude: exclude,
      running: running,
    );
    if (code != null) onChanged(code);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: languages,
      builder: (context, _) {
        final current = pickerLanguage(languages, value, exclude: exclude);
        return PickerButton(
          label: current == null ? 'Choose' : languages.resolve(current).name,
          onPressed: () => _pick(context, current),
        );
      },
    );
  }
}

/// A line saying that text for every [noun] in [language] belongs in its
/// notes for the model, with a link that opens its editor.
class LanguageNotesLink extends StatefulWidget {
  const LanguageNotesLink({
    super.key,
    required this.languages,
    required this.lookup,
    required this.language,
    required this.noun,
  });

  final LanguageList languages;
  final LanguageLookup lookup;
  final Language language;
  final String noun;

  @override
  State<LanguageNotesLink> createState() => _LanguageNotesLinkState();
}

class _LanguageNotesLinkState extends State<LanguageNotesLink> {
  late final _tap = TapGestureRecognizer()..onTap = _open;

  @override
  void dispose() {
    _tap.dispose();
    super.dispose();
  }

  void _open() => showLanguageEditor(
    context,
    widget.languages,
    widget.lookup,
    existing: widget.language,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final name = widget.language.name;
    return Text.rich(
      TextSpan(
        text:
            'To use this for every $name ${widget.noun}, set notes for '
            'the model in ',
        children: [
          TextSpan(
            text: 'language settings',
            recognizer: _tap,
            style: TextStyle(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const TextSpan(text: ' instead.'),
        ],
      ),
      style: theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }
}

/// A labelled language picker row.
class LanguageRow extends StatelessWidget {
  const LanguageRow({
    super.key,
    required this.label,
    required this.languages,
    required this.lookup,
    required this.value,
    required this.onChanged,
    this.exclude = const {},
    this.running = const {},
  });

  final String label;
  final LanguageList languages;
  final LanguageLookup lookup;
  final String? value;
  final ValueChanged<String> onChanged;

  /// Languages left out of the choices.
  final Set<String> exclude;

  /// Languages marked as having a job running.
  final Set<String> running;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: .min,
      children: [
        Flexible(child: Text(label)),
        const SizedBox(width: 12),
        LanguageDropdown(
          languages: languages,
          lookup: lookup,
          value: value,
          onChanged: onChanged,
          exclude: exclude,
          running: running,
        ),
      ],
    );
  }
}
