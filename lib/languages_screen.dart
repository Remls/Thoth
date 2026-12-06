import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'language_editor.dart';
import 'language_lookup.dart';
import 'languages.dart';
import 'library.dart';
import 'unknown_languages.dart';

/// The number of recordings in [library] marked with language [code].
int recordingsInLanguage(Library library, String code) {
  var count = 0;
  for (final section in library.scan()) {
    for (final r in section.recordings) {
      if (r.lang == code) count++;
    }
  }
  return count;
}

/// [all] with the languages that cannot be removed first, each part in
/// order of name.
List<Language> sortedLanguages(List<Language> all) => [...all]
  ..sort((a, b) {
    final fixed =
        (fixedLangs.contains(a.code) ? 0 : 1) -
        (fixedLangs.contains(b.code) ? 0 : 1);
    return fixed != 0
        ? fixed
        : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });

/// Lists the languages recordings can be transcribed in, to add, edit and
/// remove them.
class LanguagesScreen extends StatelessWidget {
  const LanguagesScreen({
    super.key,
    required this.languages,
    required this.lookup,
    required this.library,
  });

  final LanguageList languages;
  final LanguageLookup lookup;
  final Library library;

  Future<void> _explainFixed(BuildContext context, Language language) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('${language.name} cannot be removed'),
          content: Text(
            language.code == englishLang
                ? 'It is the default language for translations and summaries.'
                : 'It is the default language for transcription.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );

  Future<void> _remove(BuildContext context, Language language) async {
    final used = recordingsInLanguage(library, language.code);
    final remove = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          used > 0 ? '${language.name} is in use' : 'Remove ${language.name}?',
        ),
        content: Text(
          used > 0
              ? '$used ${used == 1 ? 'recording is' : 'recordings are'} '
                    'in ${language.name}, so it cannot be removed.'
              : 'It will no longer be offered for transcription.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(used > 0 ? 'OK' : 'Cancel'),
          ),
          if (used == 0)
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Remove'),
            ),
        ],
      ),
    );
    if (remove ?? false) languages.remove(language.code);
  }

  Future<void> _resetNotes(BuildContext context, Language language) async {
    final shipped = defaultNotes(language.code) ?? '';
    final reset = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Reset ${language.name} notes?'),
        content: Text(
          shipped.isEmpty
              ? 'Your notes will be removed.'
              : 'Your notes will be replaced with the default.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset'),
          ),
        ],
      ),
    );
    if (reset ?? false) languages.put(language.withNotes(shipped));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Languages')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showLanguageEditor(context, languages, lookup),
        icon: const Icon(Symbols.add),
        label: const Text('Add language'),
      ),
      body: ListenableBuilder(
        listenable: languages,
        builder: (context, _) {
          final unknown = unknownLanguages(library, languages);
          final disabled = Theme.of(context).colorScheme.onSurface
              .withValues(alpha: 0.38);
          return ListView(
            padding: const EdgeInsets.only(bottom: 88),
            children: [
              for (final language in sortedLanguages(languages.all))
                ListTile(
                  leading: _CodeBadge(language),
                  title: Text(language.name),
                  subtitle: Text(language.script),
                  onTap: () => showLanguageEditor(
                    context,
                    languages,
                    lookup,
                    existing: language,
                  ),
                  trailing: Row(
                    mainAxisSize: .min,
                    children: [
                      if (hasCustomNotes(language))
                        IconButton(
                          tooltip: 'Reset notes',
                          icon: const Icon(Symbols.restore_page),
                          onPressed: () => _resetNotes(context, language),
                        ),
                      if (fixedLangs.contains(language.code))
                        IconButton(
                          tooltip: 'Remove',
                          color: disabled,
                          icon: const Icon(Symbols.delete),
                          onPressed: () => _explainFixed(context, language),
                        )
                      else
                        IconButton(
                          tooltip: 'Remove',
                          icon: const Icon(Symbols.delete),
                          onPressed: () => _remove(context, language),
                        ),
                    ],
                  ),
                ),
              if (unknown.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
                  child: Text(
                    'Used in your library but not in your list',
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                for (final MapEntry(key: code, value: count) in unknown.entries)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: UnknownLanguageTile(
                      code: code,
                      count: count,
                      languages: languages,
                      lookup: lookup,
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// [language]'s code, marked when it reads right to left.
class _CodeBadge extends StatelessWidget {
  const _CodeBadge(this.language);

  final Language language;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return SizedBox(
      width: 48,
      height: 40,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                language.code,
                style: theme.textTheme.titleLarge?.copyWith(color: color),
              ),
            ),
          ),
          if (language.rtl)
            Positioned(
              right: 0,
              bottom: -4,
              child: Icon(
                Symbols.format_textdirection_r_to_l,
                size: 16,
                color: color,
                semanticLabel: 'Right to left',
              ),
            ),
        ],
      ),
    );
  }
}
