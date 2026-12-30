import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import 'anthropic.dart';
import 'backup_section.dart';
import 'confirm_dialog.dart';
import 'cookie_sites.dart';
import 'dates.dart';
import 'gemini.dart';
import 'import_presets.dart';
import 'import_presets_screen.dart';
import 'job.dart';
import 'job_keeper.dart';
import 'job_panel.dart';
import 'languages.dart';
import 'languages_screen.dart';
import 'library_actions.dart';
import 'local_models_screen.dart';
import 'markdown_view.dart';
import 'notice.dart';
import 'openai.dart';
import 'progress_text.dart';
import 'provider_logo.dart';
import 'quality_sheet.dart';
import 'session.dart';
import 'settings.dart';
import 'settings_group.dart';
import 'sheet.dart';
import 'text_generator.dart';
import 'temporary_files.dart';
import 'theme.dart';
import 'transcriber_choice.dart';
import 'trash_screen.dart';
import 'updates.dart';
import 'video_downloader.dart';
import 'video_export.dart';
import 'video_quality.dart';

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
                _Row(
                  icon: Symbols.subject,
                  title: 'Transcription language',
                  value: languages.resolve(session.transcribeLang).name,
                  onTap: () => _pickLanguage(
                    context,
                    session.transcribeLang,
                    _settings.setTranscribeLang,
                  ),
                ),
                _Row(
                  icon: Symbols.translate,
                  title: 'Translation and summary language',
                  value: languages.resolve(translateLang).name,
                  onTap: () => _pickLanguage(
                    context,
                    translateLang,
                    _settings.setTranslateLang,
                  ),
                ),
                _Row(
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
                _Row(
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
                _Row(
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
                  builder: (context, _) => _Row(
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
                _Row(
                  leading: const ProviderLogo(TextProvider.gemini),
                  title: 'Google (Gemini)',
                  value: _settings.geminiKey.isEmpty
                      ? 'No API key'
                      : _settings.geminiModelName,
                  page: true,
                  onTap: () => _push(
                    context,
                    _ProviderScreen(
                      settings: _settings,
                      provider: TextProvider.gemini,
                    ),
                  ),
                ),
                _Row(
                  leading: const ProviderLogo(TextProvider.anthropic),
                  title: 'Anthropic (Claude)',
                  value: _settings.anthropicKey.isEmpty
                      ? 'No API key'
                      : _settings.anthropicModel.isEmpty
                      ? 'No model chosen'
                      : _settings.anthropicModelName,
                  page: true,
                  onTap: () => _push(
                    context,
                    _ProviderScreen(
                      settings: _settings,
                      provider: TextProvider.anthropic,
                    ),
                  ),
                ),
                _Row(
                  leading: const ProviderLogo(TextProvider.openai),
                  title: 'OpenAI (ChatGPT)',
                  value: _settings.openaiKey.isEmpty
                      ? 'No API key'
                      : _settings.openaiModel.isEmpty
                      ? 'No model chosen'
                      : _settings.openaiModelName,
                  page: true,
                  onTap: () => _push(
                    context,
                    _ProviderScreen(
                      settings: _settings,
                      provider: TextProvider.openai,
                    ),
                  ),
                ),
                _Choice<TranscriptionProvider>(
                  icon: Symbols.graphic_eq,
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
                _Choice<TextProvider>(
                  icon: Symbols.summarize,
                  title: 'Translate and summarize with',
                  options: const [
                    (TextProvider.gemini, 'Gemini'),
                    (TextProvider.anthropic, 'Claude'),
                    (TextProvider.openai, 'ChatGPT'),
                  ],
                  icons: _providerLogos,
                  disabled: {
                    for (final p in TextProvider.values)
                      if (p != TextProvider.gemini && !_settings.ready(p)) p,
                  },
                  value: _settings.textProvider,
                  onChanged: _settings.setTextProvider,
                ),
                _Choice<TextProvider>(
                  icon: Symbols.text_to_speech,
                  title: 'Voice over with',
                  options: const [(TextProvider.gemini, 'Gemini')],
                  icons: _providerLogos,
                  value: TextProvider.gemini,
                  note: 'Voice-overs only supported through Gemini.',
                ),
              ]),
              const SettingsHeading('Video downloader'),
              SettingsGroup([
                _Row(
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
                    _CookiesScreen(
                      sites: CookieSites(_settings, session.downloader),
                    ),
                  ),
                ),
                _YtdlpRow(
                  downloader: session.downloader,
                  onTap: () => _push(
                    context,
                    _YtdlpScreen(
                      settings: _settings,
                      downloader: session.downloader,
                    ),
                  ),
                ),
              ]),
              const SettingsHeading('Appearance'),
              SettingsGroup([
                _Choice<ThemeMode>(
                  icon: Symbols.contrast,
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
                onBackup: () => _push(context, _BackupScreen(session: session)),
              ),
              const SizedBox(height: 24),
              SettingsGroup([
                FutureBuilder(
                  future: installedVersion,
                  builder: (context, version) => _Row(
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

/// A provider's key and model, with links to get a key and see usage.
class _ProviderScreen extends StatefulWidget {
  const _ProviderScreen({required this.settings, required this.provider});

  final Settings settings;
  final TextProvider provider;

  @override
  State<_ProviderScreen> createState() => _ProviderScreenState();
}

class _ProviderScreenState extends State<_ProviderScreen> {
  Settings get _settings => widget.settings;
  TextProvider get _provider => widget.provider;

  late final _key = TextEditingController(
    text: switch (_provider) {
      TextProvider.gemini => _settings.geminiKey,
      TextProvider.anthropic => _settings.anthropicKey,
      TextProvider.openai => _settings.openaiKey,
    },
  );
  bool _loading = false;
  bool _loadingVoice = false;

  String get _modelId => switch (_provider) {
    TextProvider.gemini => _settings.geminiModel,
    TextProvider.anthropic => _settings.anthropicModel,
    TextProvider.openai => _settings.openaiModel,
  };
  String get _modelName => switch (_provider) {
    TextProvider.gemini => _settings.geminiModelName,
    TextProvider.anthropic => _settings.anthropicModelName,
    TextProvider.openai => _settings.openaiModelName,
  };

  /// The assistant's name, and the company the key comes from.
  (String, String) get _names => switch (_provider) {
    TextProvider.gemini => ('Gemini', 'Google'),
    TextProvider.anthropic => ('Claude', 'Anthropic'),
    TextProvider.openai => ('ChatGPT', 'OpenAI'),
  };

  /// The name the key goes by.
  String get _keyName => switch (_provider) {
    TextProvider.gemini => 'Gemini',
    TextProvider.anthropic => 'Anthropic',
    TextProvider.openai => 'OpenAI',
  };

  Future<void> _saveKey(String key) => switch (_provider) {
    TextProvider.gemini => _settings.setGeminiKey(key),
    TextProvider.anthropic => _settings.setAnthropicKey(key),
    TextProvider.openai => _settings.setOpenAIKey(key),
  };

  Future<void> _saveModel(String model, {String name = ''}) =>
      switch (_provider) {
        TextProvider.gemini => _settings.setGeminiModel(model, name: name),
        TextProvider.anthropic => _settings.setAnthropicModel(
          model,
          name: name,
        ),
        TextProvider.openai => _settings.setOpenAIModel(model, name: name),
      };

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _pickModel() => _pick(
    title: '${_names.$1} model',
    current: _modelId,
    example: switch (_provider) {
      TextProvider.gemini => defaultGeminiModel,
      TextProvider.anthropic => 'claude-opus-5-6',
      TextProvider.openai => 'gpt-5-mini',
    },
    list: (key, client) => switch (_provider) {
      TextProvider.gemini => GeminiClient(
        apiKey: key,
        client: client,
      ).listModels(),
      TextProvider.anthropic => AnthropicClient(
        apiKey: key,
        client: client,
      ).listModels(),
      TextProvider.openai => OpenAIClient(
        apiKey: key,
        client: client,
      ).listModels(),
    },
    save: _saveModel,
    setLoading: (loading) => _loading = loading,
  );

  Future<void> _pickVoiceModel() => _pick(
    title: 'Voice-over model',
    current: _settings.voiceModel,
    example: defaultVoiceModel,
    list: (key, client) =>
        GeminiClient(apiKey: key, client: client).listVoiceModels(),
    save: _settings.setVoiceModel,
    setLoading: (loading) => _loadingVoice = loading,
  );

  /// Lets the user choose from the models [list] gets for the key, or type
  /// a model id like [example], then saves the choice with [save].
  Future<void> _pick({
    required String title,
    required String current,
    required String example,
    required Future<List<ModelInfo>> Function(String key, http.Client client)
    list,
    required Future<void> Function(String model, {String name}) save,
    required ValueChanged<bool> setLoading,
  }) async {
    final key = _key.text.trim();
    var models = const <ModelInfo>[];
    if (key.isEmpty) {
      showNotice('Enter the $_keyName API key to list models');
    } else {
      setState(() => setLoading(true));
      final client = http.Client();
      try {
        models = await list(key, client);
      } catch (e) {
        showFailure('Could not load models', detail: '$e');
      } finally {
        client.close();
        if (mounted) setState(() => setLoading(false));
      }
    }
    if (!mounted) return;
    final picked = await showSheet<ModelInfo>(
      context,
      builder: (context) =>
          _ModelSheet(title: title, models: models, current: current),
    );
    if (picked == null || !mounted) return;
    if (picked.id.isNotEmpty) {
      await save(picked.id, name: picked.name);
      return;
    }
    final typed = await _askModelId(current, example);
    if (typed != null && typed.trim().isNotEmpty) await save(typed);
  }

  Future<String?> _askModelId(String current, String example) {
    final controller = TextEditingController(text: current);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Model ID'),
        content: TextField(
          controller: controller,
          autofocus: true,
          autocorrect: false,
          decoration: InputDecoration(hintText: 'e.g. $example'),
          onSubmitted: (value) => Navigator.pop(context, value),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _open(String url) async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } on PlatformException {
      opened = false;
    }
    if (!opened) showNotice('Could not open $url');
  }

  /// The row for a model, with a spinner while its list is [loading].
  Widget _modelRow({
    required IconData icon,
    required String title,
    required String id,
    required String name,
    required bool loading,
    required VoidCallback onTap,
  }) => _Row(
    icon: icon,
    title: title,
    value: id.isEmpty ? 'None chosen' : name,
    detail: name == id ? null : id,
    trailing: loading
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : null,
    onTap: loading ? () {} : onTap,
  );

  @override
  Widget build(BuildContext context) {
    final (keys, billing) = switch (_provider) {
      TextProvider.gemini => (
        'https://aistudio.google.com/apikey',
        'https://aistudio.google.com/billing',
      ),
      TextProvider.anthropic => (
        'https://platform.claude.com/settings/keys',
        'https://platform.claude.com/settings/billing',
      ),
      TextProvider.openai => (
        'https://platform.openai.com/api-keys',
        'https://platform.openai.com/usage',
      ),
    };
    final links = [
      (Symbols.key, 'Get an API key', keys),
      (Symbols.bar_chart, 'Usage and billing', billing),
    ];
    final (name, company) = _names;
    return Scaffold(
      appBar: AppBar(title: Text('$company ($name)')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          _KeyField(controller: _key, label: 'API key', onChanged: _saveKey),
          const SizedBox(height: 16),
          ListenableBuilder(
            listenable: _settings,
            builder: (context, _) => SettingsGroup([
              _modelRow(
                icon: Symbols.tune,
                title: 'Model',
                id: _modelId,
                name: _modelName,
                loading: _loading,
                onTap: _pickModel,
              ),
              if (_provider == TextProvider.gemini)
                _modelRow(
                  icon: Symbols.text_to_speech,
                  title: 'Voice-over model',
                  id: _settings.voiceModel,
                  name: _settings.voiceModelName,
                  loading: _loadingVoice,
                  onTap: _pickVoiceModel,
                ),
            ]),
          ),
          const SizedBox(height: 24),
          SettingsGroup([
            for (final (icon, label, url) in links)
              _Row(
                icon: icon,
                title: label,
                trailing: const Icon(Symbols.open_in_new),
                onTap: () => _open(url),
              ),
          ]),
          if (_provider != TextProvider.gemini)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                'Billed separately from a $name subscription.',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The models to choose from: the main ones, and the rest after "Show all
/// models". Pops with the chosen [ModelInfo], or one with an empty id to
/// type an id.
class _ModelSheet extends StatefulWidget {
  const _ModelSheet({
    required this.title,
    required this.models,
    required this.current,
  });

  final String title;
  final List<ModelInfo> models;
  final String current;

  @override
  State<_ModelSheet> createState() => _ModelSheetState();
}

class _ModelSheetState extends State<_ModelSheet> {
  late bool _all =
      !widget.models.any((m) => m.main) ||
      widget.models.any((m) => !m.main && m.id == widget.current);

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final m in widget.models)
        if (_all || m.main) m,
    ];
    final hidden = widget.models.length - shown.length;
    return SheetBody(
      title: widget.title,
      children: [
        for (final m in shown)
          SheetOption(
            title: m.name,
            subtitle: m.name == m.id ? null : m.id,
            selected: m.id == widget.current,
            onTap: () => Navigator.pop(context, m),
          ),
        if (shown.isNotEmpty) const SheetDivider(),
        if (hidden > 0)
          SheetOption(
            leading: const Icon(Symbols.expand_more),
            title: 'Show all models ($hidden more)',
            onTap: () => setState(() => _all = true),
          ),
        SheetOption(
          leading: const Icon(Symbols.edit),
          title: 'Enter a model ID…',
          onTap: () => Navigator.pop<ModelInfo>(context, (
            id: '',
            name: '',
            main: false,
          )),
        ),
      ],
    );
  }
}

/// The app's version, a check for a newer release, its licenses, and who
/// made it.
class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key, required this.session});

  final Session session;

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  bool _checking = false;

  AppRelease? get _latest => appUpdates.release;
  String? _failure;
  String? _version;

  @override
  void initState() {
    super.initState();
    installedVersion.then((v) {
      if (mounted) setState(() => _version = v);
    });
    if (appUpdates.available != null && _latest == null) _check();
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _failure = null;
    });
    try {
      await appUpdates.check();
    } catch (e) {
      if (mounted) setState(() => _failure = 'Could not check: $e');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  String? get _checkStatus {
    if (_checking) return 'Checking…';
    if (_failure != null) return _failure;
    final latest = _latest;
    final version = _version;
    if (latest != null && version != null) {
      return isNewerVersion(latest.version, version)
          ? 'Version ${latest.version} is available'
          : latestVersionText;
    }
    return lastChecked(widget.session.settings.updateChecked, DateTime.now());
  }

  bool get _updateFound {
    final latest = _latest;
    final version = _version;
    return !_checking &&
        latest != null &&
        version != null &&
        isNewerVersion(latest.version, version);
  }

  /// Shows [release]'s notes, then downloads the build for this phone,
  /// unless it is there already, and hands it to the system installer.
  Future<void> _update(AppRelease release) async {
    const installer = AndroidUpdateInstaller();
    final asset = apkFor(release, await installer.abis());
    final cache = await getTemporaryDirectory();
    if (!mounted) return;
    if (asset == null) {
      showNotice('This release has no build for this phone');
      return;
    }
    var apk = completeUpdate(cache, asset);
    final go = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Thoth ${release.version}'),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: .start,
            children: [
              if (release.notes.trim().isNotEmpty)
                Flexible(
                  child: MarkdownView(
                    release.notes.trim(),
                    padding: EdgeInsets.zero,
                  ),
                ),
              if (apk == null) ...[
                const SizedBox(height: 8),
                Text(
                  'Download size ${formatBytes(asset.size)}',
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(apk == null ? 'Download and install' : 'Install'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    apk ??= await _downloadUpdate(release, asset, cache);
    if (apk == null || !appOnScreen) return;
    try {
      await installer.install(apk);
    } on PlatformException catch (e) {
      showFailure('Could not open the installer', detail: e.message);
    }
  }

  /// Downloads [asset] behind a dialog. Null when that fails or is
  /// cancelled.
  Future<File?> _downloadUpdate(
    AppRelease release,
    ReleaseAsset asset,
    Directory cache,
  ) async {
    final job = UpdateDownloadJob(asset, cache);
    final navigator = Navigator.of(context);
    final dialog = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Downloading update'),
          content: ListenableBuilder(
            listenable: job,
            builder: (context, _) => Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                LinearProgressIndicator(value: job.progress),
                const SizedBox(height: 12),
                Text(job.status),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: job.cancel, child: const Text('Cancel')),
          ],
        ),
      ),
    );
    unawaited(navigator.push(dialog));
    await widget.session.runAppJob(.appUpdate, 'Thoth ${release.version}', job);
    if (dialog.isActive) navigator.removeRoute(dialog);
    if (job.state == JobState.failed) {
      showFailure('Could not download the update', detail: job.error);
    }
    return job.apk;
  }

  Future<void> _open(String url) async {
    var opened = false;
    try {
      opened = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
    } on PlatformException {
      opened = false;
    }
    if (!opened) showNotice('Could not open $url');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final link = TextStyle(
      color: theme.colorScheme.primary,
      fontWeight: FontWeight.w600,
    );
    TextSpan linked(String text, String url) => TextSpan(
      text: text,
      style: link,
      recognizer: TapGestureRecognizer()..onTap = () => _open(url),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('About')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const SettingsHeading('About the app'),
          SettingsGroup([
            _Row(
              icon: Symbols.info,
              title: 'Version',
              value: _version,
              onTap: () {},
            ),
            _Row(
              icon: Symbols.system_update,
              title: 'Check for updates',
              value: _checkStatus,
              trailing: _checking
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : _updateFound
                  ? FilledButton(
                      onPressed: () => _update(_latest!),
                      child: const Text('Update'),
                    )
                  : null,
              onTap: _checking ? () {} : _check,
            ),
            _Row(
              icon: Symbols.description,
              title: 'Open-source licenses',
              page: true,
              onTap: () =>
                  showLicensePage(context: context, applicationName: 'Thoth'),
            ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
            child: Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'Created by '),
                  linked('Remls', 'https://remls.io'),
                  const TextSpan(text: '.\nThis project is open source on '),
                  linked('GitHub', 'https://github.com/Remls/Thoth'),
                  const TextSpan(
                    text:
                        '.\nThis tool is free to use, and will always remain '
                        'that way.\nIf you found it useful, consider supporting '
                        'me on ',
                  ),
                  linked('Ko-fi', 'https://ko-fi.com/remls'),
                  const TextSpan(text: '.'),
                ],
              ),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.6,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The settings row for yt-dlp, with its version once known.
class _YtdlpRow extends StatefulWidget {
  const _YtdlpRow({required this.downloader, required this.onTap});

  final VideoDownloader downloader;
  final VoidCallback onTap;

  @override
  State<_YtdlpRow> createState() => _YtdlpRowState();
}

class _YtdlpRowState extends State<_YtdlpRow> {
  String? _version;

  @override
  void initState() {
    super.initState();
    widget.downloader.version().then((v) {
      if (mounted) setState(() => _version = v);
    }, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) => _Row(
    icon: Symbols.info,
    title: 'About yt-dlp',
    value: _version == null ? null : 'Version $_version',
    page: true,
    onTap: widget.onTap,
  );
}

/// yt-dlp's version and a check for a newer one.
class _YtdlpScreen extends StatefulWidget {
  const _YtdlpScreen({required this.settings, required this.downloader});

  final Settings settings;
  final VideoDownloader downloader;

  @override
  State<_YtdlpScreen> createState() => _YtdlpScreenState();
}

class _YtdlpScreenState extends State<_YtdlpScreen> {
  String? _version;
  bool _updating = false;

  /// Whether a check has left yt-dlp at its latest version while this
  /// screen has been open.
  bool _latest = false;

  @override
  void initState() {
    super.initState();
    widget.downloader.version().then((v) {
      if (mounted) setState(() => _version = v);
    }, onError: (_) {});
  }

  Future<void> _update() async {
    setState(() => _updating = true);
    try {
      final updated = await widget.downloader.update();
      await widget.settings.setYtdlpChecked(DateTime.now());
      if (mounted) {
        setState(() {
          _latest = true;
          _version = updated ?? _version;
        });
      }
      if (updated != null) showNotice('Updated to yt-dlp $updated');
    } on DownloadFailure catch (e) {
      showFailure('Could not update yt-dlp', detail: e.message);
    } finally {
      if (mounted) setState(() => _updating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('About yt-dlp')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          SettingsGroup([
            _Row(
              icon: Symbols.info,
              title: 'Version',
              value: _version,
              onTap: () {},
            ),
            _Row(
              icon: Symbols.system_update,
              title: 'Check for updates',
              value: _updating
                  ? 'Checking…'
                  : _latest
                  ? latestVersionText
                  : lastChecked(widget.settings.ytdlpChecked, DateTime.now()),
              trailing: _updating
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: _updating ? () {} : _update,
            ),
          ]),
        ],
      ),
    );
  }
}

/// The sites yt-dlp has cookies for, signing in to more, and importing a
/// cookies file.
class _CookiesScreen extends StatelessWidget {
  const _CookiesScreen({required this.sites});

  final CookieSites sites;

  Future<void> _signIn(BuildContext context) async {
    const other = '';
    final url = await showSheet<String>(
      context,
      builder: (context) => SheetBody(
        title: 'Sign in to',
        children: [
          for (final (name, url) in cookieSiteChoices)
            SheetOption(
              leading: const Icon(Symbols.public),
              title: name,
              onTap: () => Navigator.pop(context, url),
            ),
          const SheetDivider(),
          SheetOption(
            leading: const Icon(Symbols.add),
            title: 'Other site',
            onTap: () => Navigator.pop(context, other),
          ),
        ],
      ),
    );
    if (url == null || !context.mounted) return;
    var address = url;
    if (url == other) {
      final typed = await promptName(
        context,
        title: 'Site address',
        action: 'Open',
      );
      final host = typed == null ? null : siteHost(typed);
      if (typed == null) return;
      if (host == null) {
        showFailure('That is not a site address');
        return;
      }
      address = 'https://$host';
    }
    try {
      if (!await sites.signIn(address)) return;
      showNotice('Signed in to ${cookieHostFor(address)}');
    } on DownloadFailure catch (e) {
      showFailure('Could not sign in', detail: e.message);
    }
  }

  Future<void> _import() async {
    final picked = await FilePicker.pickFile();
    final path = picked?.path;
    try {
      if (path == null) return;
      if (await sites.importFile(path)) {
        showNotice('Cookies imported');
      } else {
        showFailure('That file has no cookies in it');
      }
    } on DownloadFailure catch (e) {
      showFailure('Could not import the cookies', detail: e.message);
    } finally {
      await FilePicker.clearTemporaryFiles();
    }
  }

  Future<void> _signOutAll(BuildContext context) async {
    final go = await confirmAction(
      context,
      title: 'Sign out of all sites?',
      body: 'yt-dlp will download as if signed out everywhere.',
      action: 'Sign out',
      destructive: true,
    );
    if (go) await sites.signOutAll();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Cookies')),
      body: ListenableBuilder(
        listenable: sites.settings,
        builder: (context, _) {
          final now = DateTime.now();
          final signedIn = sites.sites;
          final imported = sites.imported;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              if (signedIn.isNotEmpty || imported != null) ...[
                const SettingsHeading('Signed in'),
                SettingsGroup([
                  for (final site in signedIn)
                    _Row(
                      icon: Symbols.public,
                      title: site.host,
                      value: 'Signed in ${shortDate(site.at, now)}',
                      trailing: IconButton(
                        tooltip: 'Sign out',
                        icon: const Icon(Symbols.logout),
                        onPressed: () => sites.signOut(site.host),
                      ),
                      onTap: () {},
                    ),
                  if (imported != null)
                    _Row(
                      icon: Symbols.description,
                      title: 'Imported cookies file',
                      value: 'Imported ${shortDate(imported, now)}',
                      trailing: IconButton(
                        tooltip: 'Remove',
                        icon: const Icon(Symbols.logout),
                        onPressed: sites.forgetImport,
                      ),
                      onTap: () {},
                    ),
                ]),
              ],
              const SettingsHeading('Add'),
              SettingsGroup([
                _Row(
                  icon: Symbols.login,
                  title: 'Sign in to a site',
                  page: true,
                  onTap: () => _signIn(context),
                ),
                _Row(
                  icon: Symbols.upload_file,
                  title: 'Import cookies.txt',
                  onTap: _import,
                ),
              ]),
              if (signedIn.isNotEmpty || imported != null) ...[
                const SizedBox(height: 24),
                SettingsGroup([
                  ListTile(
                    leading: Icon(
                      Symbols.delete,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    title: Text(
                      'Sign out of all sites',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                    onTap: () => _signOutAll(context),
                  ),
                ]),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// Creating a backup of the library and restoring one.
class _BackupScreen extends StatelessWidget {
  const _BackupScreen({required this.session});

  final Session session;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Backup and restore')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              'A backup is one zip file with every recording and its '
              'transcript, translations, summaries, notes and context, and '
              'your language list. The trash, API keys and the other settings '
              'are left out.',
            ),
          ),
          const SizedBox(height: 16),
          SettingsGroup([BackupSection(session: session)]),
        ],
      ),
    );
  }
}

/// A settings row: [title] with its current [value] below. A row that opens
/// a [page] ends with a chevron.
class _Row extends StatelessWidget {
  const _Row({
    this.icon,
    this.leading,
    required this.title,
    this.value,
    this.detail,
    this.page = false,
    this.trailing,
    required this.onTap,
  });

  final IconData? icon;

  /// Shown in place of [icon].
  final Widget? leading;
  final String title;
  final String? value;

  /// A second, smaller line below [value].
  final String? detail;
  final bool page;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      leading: leading ?? Icon(icon),
      title: Text(title),
      subtitle: value == null
          ? null
          : Column(
              mainAxisSize: .min,
              crossAxisAlignment: .start,
              children: [
                Text(value!, maxLines: 1, overflow: .ellipsis),
                if (detail != null)
                  Text(
                    detail!,
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
      trailing: trailing ?? (page ? const Icon(Symbols.chevron_right) : null),
      onTap: onTap,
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
        keep: {...liveVideoFolders, ?widget.session.audioCopy?.path},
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
        builder: (context, size) => _Row(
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
                widget.session.anyJobRunning || widget.session.makingAudioCopy;
            final data = found.data;
            return _Row(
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
      _Row(
        icon: Symbols.settings_backup_restore,
        title: 'Backup and restore',
        page: true,
        onTap: widget.onBackup,
      ),
    ]);
  }
}

/// Each provider's logo, for the options that choose one.
const _providerLogos = {
  TextProvider.gemini: ProviderLogo(TextProvider.gemini),
  TextProvider.anthropic: ProviderLogo(TextProvider.anthropic),
  TextProvider.openai: ProviderLogo(TextProvider.openai),
};

/// A setting chosen from a few [options], one active at a time, leaving
/// [disabled] ones greyed out. Without [onChanged] the whole choice is
/// greyed out, with [note] below it.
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

  final IconData icon;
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
              Icon(icon, color: theme.colorScheme.onSurfaceVariant),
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

class _KeyField extends StatefulWidget {
  const _KeyField({
    required this.controller,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final ValueChanged<String> onChanged;

  @override
  State<_KeyField> createState() => _KeyFieldState();
}

class _KeyFieldState extends State<_KeyField> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      obscureText: _hidden,
      autocorrect: false,
      enableSuggestions: false,
      decoration: InputDecoration(
        border: const OutlineInputBorder(),
        labelText: widget.label,
        suffixIcon: IconButton(
          tooltip: _hidden ? 'Show' : 'Hide',
          icon: Icon(_hidden ? Symbols.visibility : Symbols.visibility_off),
          onPressed: () => setState(() => _hidden = !_hidden),
        ),
      ),
      onChanged: widget.onChanged,
    );
  }
}
