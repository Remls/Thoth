import 'dart:async';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import '../ai/provider_logo.dart';
import '../ai/text_provider.dart';
import '../export/video_export.dart';
import '../importing/cookie_sites.dart';
import '../importing/import_presets.dart';
import '../importing/import_presets_screen.dart';
import '../importing/quality_sheet.dart';
import '../importing/video_quality.dart';
import '../languages/language_picker.dart';
import '../languages/languages.dart';
import '../languages/languages_screen.dart';
import '../library/backup_section.dart';
import '../library/temporary_files.dart';
import '../library/trash_screen.dart';
import '../on_screen_text/on_screen_text_icon.dart';
import '../session.dart';
import '../transcription/transcriber_choice.dart';
import '../ui/confirm_dialog.dart';
import '../ui/progress_text.dart';
import '../ui/theme.dart';
import 'about_screen.dart';
import 'cookies_screen.dart';
import 'local_models_screen.dart';
import 'provider_screen.dart';
import 'settings.dart';
import 'settings_group.dart';
import 'updates.dart';
import 'ytdlp_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.session});

  final Session session;

  Settings get _settings => session.settings;

  Future<void> _pickLanguage(
    BuildContext context,
    String current,
    ValueChanged<String> save,
  ) async {
    final code = await pickLanguage(
      context,
      session.languages,
      session.languageLookup,
      current: current,
    );
    if (code != null) save(code);
  }

  void _push(BuildContext context, Widget screen) =>
      Navigator.push(context, MaterialPageRoute<void>(builder: (_) => screen));

  /// Asks for one of the providers, of which only Gemini can be chosen before it
  /// is ready.
  Widget _providerChoice({
    required Widget icon,
    required String title,
    required TextProvider value,
    required ValueChanged<TextProvider> onChanged,
  }) => _Choice<TextProvider>(
    icon: icon,
    title: title,
    options: [for (final p in TextProvider.values) (p, p.assistant)],
    icons: _providerLogos,
    disabled: {
      for (final p in TextProvider.values)
        if (p != .gemini && !_settings.ready(p)) p,
    },
    value: value,
    onChanged: onChanged,
  );

  @override
  Widget build(BuildContext context) {
    final languages = session.languages;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge([_settings, languages]),
        builder: (context, _) {
          final translateLang = languages.contains(_settings.translateLang)
              ? _settings.translateLang
              : englishLang;
          final count = languages.all.length;
          final presets = ImportPresets(_settings).all.length + 1;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              const SettingsHeading('Defaults and presets'),
              SettingsGroup([
                SettingsRow(
                  icon: Symbols.subject,
                  title: 'Transcription language',
                  value: languages.resolve(session.transcribeLang).name,
                  onTap: () => _pickLanguage(
                    context,
                    session.transcribeLang,
                    _settings.setTranscribeLang,
                  ),
                ),
                SettingsRow(
                  icon: Symbols.translate,
                  title: 'Translation and summary language',
                  value: languages.resolve(translateLang).name,
                  onTap: () => _pickLanguage(
                    context,
                    translateLang,
                    _settings.setTranslateLang,
                  ),
                ),
                SettingsRow(
                  icon: Symbols.high_quality,
                  title: 'Video download quality',
                  value: qualityLabel(_settings.downloadQuality, null, null),
                  onTap: () => pickQuality(
                    context,
                    quality: _settings.downloadQuality,
                    onChanged: (quality) =>
                        _settings.setDownloadQuality(quality ?? defaultQuality),
                    info: ValueNotifier(null),
                  ),
                ),
                SettingsRow(
                  icon: Symbols.bookmarks,
                  title: 'Import presets',
                  value: '$presets ${presets == 1 ? 'preset' : 'presets'}',
                  page: true,
                  onTap: () =>
                      _push(context, ImportPresetsScreen(session: session)),
                ),
              ]),
              const SettingsHeading('Languages'),
              SettingsGroup([
                SettingsRow(
                  icon: Symbols.language,
                  title: 'Languages and fonts',
                  value: '$count ${count == 1 ? 'language' : 'languages'}',
                  page: true,
                  onTap: () => _push(
                    context,
                    LanguagesScreen(
                      languages: languages,
                      lookup: session.languageLookup,
                      library: session.library,
                      settings: session.settings,
                      fonts: session.fonts,
                    ),
                  ),
                ),
              ]),
              const SettingsHeading('AI models'),
              SettingsGroup([
                ListenableBuilder(
                  listenable: session.localModels,
                  builder: (context, _) => SettingsRow(
                    icon: Symbols.smartphone,
                    title: 'Local model (TinyASR)',
                    value: switch (session.localModels.downloaded) {
                      [] => 'No languages downloaded',
                      final models => models.map((m) => m.title).join(', '),
                    },
                    page: true,
                    onTap: () =>
                        _push(context, LocalModelsScreen(session: session)),
                  ),
                ),
                for (final provider in TextProvider.values)
                  SettingsRow(
                    leading: ProviderLogo(provider),
                    title: provider.title,
                    value: _settings.key(provider).isEmpty
                        ? 'No API key'
                        : _settings.model(provider).isEmpty
                        ? 'No model chosen'
                        : _settings.modelName(provider),
                    page: true,
                    onTap: () => _push(
                      context,
                      ProviderScreen(settings: _settings, provider: provider),
                    ),
                  ),
                _Choice<TranscriptionProvider>(
                  icon: const Icon(Symbols.graphic_eq),
                  title: 'Transcribe with',
                  options: [
                    for (final provider in TranscriptionProvider.values)
                      (provider, provider.label),
                  ],
                  icons: transcriptionIcons,
                  value: _settings.transcriptionProvider,
                  onChanged: _settings.setTranscriptionProvider,
                  note:
                      _settings.transcriptionProvider ==
                          TranscriptionProvider.local
                      ? _settings.geminiKey.isEmpty
                            ? 'Languages without a local model need a Gemini API key.'
                            : 'Languages without a local model will fall back to Gemini.'
                      : null,
                ),
                _providerChoice(
                  icon: const OnScreenTextIcon(),
                  title: 'Read on-screen text with',
                  value: _settings.screenTextProvider,
                  onChanged: _settings.setScreenTextProvider,
                ),
                _providerChoice(
                  icon: const Icon(Symbols.summarize),
                  title: 'Translate and summarize with',
                  value: _settings.textProvider,
                  onChanged: _settings.setTextProvider,
                ),
                _Choice<TextProvider>(
                  icon: const Icon(Symbols.text_to_speech),
                  title: 'Voice over with',
                  options: const [(TextProvider.gemini, 'Gemini')],
                  icons: _providerLogos,
                  value: TextProvider.gemini,
                  note: 'Voice-overs are always made with Gemini.',
                ),
              ]),
              const SettingsHeading('Video downloader'),
              SettingsGroup([
                SettingsRow(
                  icon: Symbols.cookie,
                  title: 'Cookies',
                  value: switch (CookieSites(
                    _settings,
                    session.downloader,
                  ).count) {
                    0 => 'None',
                    1 => 'Signed in to 1 site',
                    final n => 'Signed in to $n sites',
                  },
                  page: true,
                  onTap: () => _push(
                    context,
                    CookiesScreen(
                      sites: CookieSites(_settings, session.downloader),
                    ),
                  ),
                ),
                YtdlpRow(
                  downloader: session.downloader,
                  onTap: () => _push(
                    context,
                    YtdlpScreen(
                      settings: _settings,
                      downloader: session.downloader,
                    ),
                  ),
                ),
              ]),
              const SettingsHeading('Appearance'),
              SettingsGroup([
                _Choice<ThemeMode>(
                  icon: const Icon(Symbols.contrast),
                  title: 'Theme',
                  icons: const {
                    ThemeMode.system: Icon(Symbols.brightness_auto),
                    ThemeMode.light: Icon(Symbols.light_mode),
                    ThemeMode.dark: Icon(Symbols.dark_mode),
                  },
                  options: const [
                    (ThemeMode.system, 'Auto'),
                    (ThemeMode.light, 'Light'),
                    (ThemeMode.dark, 'Dark'),
                  ],
                  value: _settings.themeMode,
                  onChanged: _settings.setThemeMode,
                ),
                SwitchListTile(
                  secondary: const Icon(Symbols.palette),
                  title: const Text('Wallpaper colors'),
                  subtitle: wallpaperColorsAvailable
                      ? null
                      : const Text('Needs Android 12 or later'),
                  value: wallpaperColorsAvailable && _settings.wallpaperColors,
                  onChanged: wallpaperColorsAvailable
                      ? _settings.setWallpaperColors
                      : null,
                ),
              ]),
              const SettingsHeading('Storage'),
              _StorageGroup(
                session: session,
                onBackup: () => _push(context, BackupScreen(session: session)),
              ),
              const SizedBox(height: 24),
              SettingsGroup([
                FutureBuilder(
                  future: installedVersion,
                  builder: (context, version) => SettingsRow(
                    leading: Badge(
                      isLabelVisible: appUpdates.available != null,
                      child: const Icon(Symbols.info),
                    ),
                    title: 'About',
                    value: version.hasData ? 'Version ${version.data}' : null,
                    page: true,
                    onTap: () => _push(context, AboutScreen(session: session)),
                  ),
                ),
              ]),
            ],
          );
        },
      ),
    );
  }
}

/// The trash, temporary files and backups, with the space the first two
/// take.
class _StorageGroup extends StatefulWidget {
  const _StorageGroup({required this.session, required this.onBackup});

  final Session session;
  final VoidCallback onBackup;

  @override
  State<_StorageGroup> createState() => _StorageGroupState();
}

class _StorageGroupState extends State<_StorageGroup> {
  Future<int>? _trash;
  Future<({List<String> paths, int bytes})>? _temporary;

  String get _root => widget.session.library.root.path;

  @override
  void initState() {
    super.initState();
    _measure();
  }

  void _measure() {
    _trash = folderSize('$_root/.trash');
    _temporary = getTemporaryDirectory().then(
      (cache) => scanTemporaryFiles(
        _root,
        cache.path,
        keep: {...liveVideoFolders, ?widget.session.audio.copy?.path},
      ),
    );
  }

  Future<void> _openTrash() async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => TrashScreen(library: widget.session.library),
      ),
    );
    if (mounted) setState(_measure);
  }

  Future<void> _clear(({List<String> paths, int bytes}) found) async {
    final clear = await confirmAction(
      context,
      title: 'Clear temporary files?',
      body:
          'This frees ${formatBytes(found.bytes)}, and includes:\n'
          '\u2022 Copies made so some recordings can play in the app\n'
          '\u2022 Copies made to play voice-overs\n'
          '\u2022 Preprocessed audio files sent to the transcriber\n'
          '\u2022 Readings of on-screen text, kept for detecting it again\n'
          '\u2022 Exported videos and files kept after sharing\n'
          '\u2022 Files left behind by a force-quit or crash while a job '
          'was running',
      action: 'Clear',
      destructive: true,
    );
    if (!clear || !mounted) return;
    await deleteTemporaryFiles(found.paths);
    if (mounted) setState(_measure);
  }

  @override
  Widget build(BuildContext context) {
    return SettingsGroup([
      FutureBuilder(
        future: _trash,
        builder: (context, size) => SettingsRow(
          icon: Symbols.delete,
          title: 'Trash',
          value: size.hasData ? formatBytes(size.data!) : null,
          page: true,
          onTap: _openTrash,
        ),
      ),
      ListenableBuilder(
        listenable: widget.session,
        builder: (context, _) => FutureBuilder(
          future: _temporary,
          builder: (context, found) {
            final busy =
                widget.session.anyJobRunning || widget.session.audio.makingCopy;
            final data = found.data;
            return SettingsRow(
              icon: Symbols.cleaning_services,
              title: 'Clear temporary files',
              value: busy
                  ? 'Wait for running jobs to finish'
                  : data == null
                  ? null
                  : formatBytes(data.bytes),
              onTap: busy || data == null || data.paths.isEmpty
                  ? null
                  : () => _clear(data),
            );
          },
        ),
      ),
      SettingsRow(
        icon: Symbols.settings_backup_restore,
        title: 'Backup and restore',
        page: true,
        onTap: widget.onBackup,
      ),
    ]);
  }
}

final _providerLogos = {
  for (final provider in TextProvider.values) provider: ProviderLogo(provider),
};

/// One of a few [options], with [disabled] ones greyed out. Without [onChanged]
/// all of it is greyed out, with [note] below.
class _Choice<T> extends StatelessWidget {
  const _Choice({
    required this.icon,
    required this.title,
    required this.options,
    required this.value,
    this.icons = const {},
    this.disabled = const {},
    this.onChanged,
    this.note,
  });

  final Widget icon;
  final String title;
  final List<(T, String)> options;
  final T value;

  /// The icon shown beside each option that has one.
  final Map<T, Widget> icons;
  final Set<T> disabled;
  final ValueChanged<T>? onChanged;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          Row(
            children: [
              IconTheme.merge(
                data: IconThemeData(color: theme.colorScheme.onSurfaceVariant),
                child: icon,
              ),
              const SizedBox(width: 16),
              Expanded(child: Text(title, style: theme.textTheme.bodyLarge)),
            ],
          ),
          const SizedBox(height: 12),
          SegmentedButton<T>(
            showSelectedIcon: false,
            segments: [
              for (final (option, label) in options)
                ButtonSegment(
                  value: option,
                  label: Text(label),
                  icon: icons[option],
                  enabled: !disabled.contains(option),
                ),
            ],
            selected: {value},
            onSelectionChanged: onChanged == null
                ? null
                : (s) => onChanged!(s.single),
          ),
          if (note != null) ...[
            const SizedBox(height: 8),
            Text(
              note!,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
