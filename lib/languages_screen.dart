import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import 'confirm_dialog.dart';
import 'font_store.dart';
import 'language_editor.dart';
import 'language_lookup.dart';
import 'languages.dart';
import 'library.dart';
import 'settings.dart';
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

/// Lists the languages recordings can be transcribed in, to add, edit and
/// remove them.
class LanguagesScreen extends StatelessWidget {
  const LanguagesScreen({
    super.key,
    required this.languages,
    required this.lookup,
    required this.library,
    required this.settings,
    required this.fonts,
  });

  final LanguageList languages;
  final LanguageLookup lookup;
  final Library library;
  final Settings settings;
  final FontStore fonts;

  List<String> _lockReasons(Language language) => lockReasons(
    language,
    transcribeLang: settings.transcribeLang,
    translateLang: settings.translateLang,
  );

  Future<void> _explainLocked(BuildContext context, Language language) =>
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('${language.name} cannot be removed'),
          content: Text(_lockReasons(language).join('\n\n')),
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
    if (used > 0) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('${language.name} is in use'),
          content: Text(
            '$used ${used == 1 ? 'recording is' : 'recordings are'} '
            'in ${language.name}, so it cannot be removed.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    final remove = await confirmAction(
      context,
      title: 'Remove ${language.name}?',
      body: 'It will no longer be offered for transcription.',
      action: 'Remove',
      destructive: true,
    );
    if (remove) languages.remove(language.code);
  }

  Future<void> _reset(BuildContext context, Language language) async {
    final reset = await confirmAction(
      context,
      title: 'Reset ${language.name} to default?',
      body:
          'Its direction, text size, notes and subtitle line settings go '
          'back to the defaults.',
      action: 'Reset',
      destructive: true,
    );
    if (reset) languages.put(withDefaults(language));
  }

  /// [language]'s script and font, and how its font's download stands.
  Widget _subtitle(BuildContext context, Language language) {
    final scheme = Theme.of(context).colorScheme;
    final font = language.font;
    final status = switch (fonts.stateOf(font)) {
      FontState.downloading => (
        switch (fonts.progressOf(font)) {
          (final got, final total) when total >= got && total > 0 =>
            'Downloading font, ${_mb(got)} of ${_mb(total)} MB',
          _ => 'Downloading font',
        },
        scheme.primary,
      ),
      FontState.failed => ('Font not downloaded', scheme.error),
      _ => null,
    };
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: [language.script, if (font.isNotEmpty) font].join(', '),
          ),
          if (status case (final text, final color))
            TextSpan(
              text: '\n$text',
              style: TextStyle(color: color),
            ),
        ],
      ),
    );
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
        listenable: Listenable.merge([languages, settings, fonts]),
        builder: (context, _) {
          final pinned = {
            for (final l in languages.all)
              if (_lockReasons(l).isNotEmpty) l.code,
          };
          final unknown = unknownLanguages(library, languages);
          final disabled = Theme.of(context).colorScheme.onSurface
              .withValues(alpha: 0.38);
          return ListView(
            padding: const EdgeInsets.only(bottom: 88),
            children: [
              for (final language in sortedLanguages(
                languages.all,
                pinned: pinned,
              ))
                ListTile(
                  leading: _CodeBadge(language),
                  title: Text(language.name),
                  subtitle: _subtitle(context, language),
                  onTap: () => showLanguageEditor(
                    context,
                    languages,
                    lookup,
                    existing: language,
                  ),
                  trailing: Row(
                    mainAxisSize: .min,
                    children: [
                      if (fonts.stateOf(language.font) == FontState.failed)
                        IconButton(
                          tooltip: 'Download font again',
                          icon: const Icon(Symbols.refresh),
                          onPressed: () => fonts.fetch([language.font]),
                        ),
                      if (hasCustomSettings(language))
                        IconButton(
                          tooltip: 'Reset to default',
                          icon: const Icon(Symbols.restore_page),
                          onPressed: () => _reset(context, language),
                        ),
                      if (pinned.contains(language.code))
                        IconButton(
                          tooltip: 'Remove',
                          color: disabled,
                          icon: const Icon(Symbols.delete),
                          onPressed: () => _explainLocked(context, language),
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

/// [bytes] in whole megabytes, at least 1.
String _mb(int bytes) => '${(bytes / 1000000).round().clamp(1, 1 << 20)}';
