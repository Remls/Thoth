import 'dart:async';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../ai/ai_client.dart';
import '../ai/gemini.dart';
import '../ai/text_generator.dart';
import '../ai/text_provider.dart';
import '../ui/notice.dart';
import '../ui/open_link.dart';
import '../ui/sheet.dart';
import 'settings.dart';
import 'settings_group.dart';

/// A provider's key and model, with its links.
class ProviderScreen extends StatefulWidget {
  const ProviderScreen({
    super.key,
    required this.settings,
    required this.provider,
  });

  final Settings settings;
  final TextProvider provider;

  @override
  State<ProviderScreen> createState() => _ProviderScreenState();
}

class _ProviderScreenState extends State<ProviderScreen> {
  Settings get _settings => widget.settings;
  TextProvider get _provider => widget.provider;

  late final _key = TextEditingController(text: _settings.key(_provider));
  bool _loading = false;
  bool _loadingVoice = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _pickModel() => _pick(
    title: '${_provider.assistant} model',
    current: _settings.model(_provider),
    example: _provider.exampleModel,
    list: (key, client) => aiClient(_provider, key, client).listModels(),
    save: (model, {name = ''}) =>
        _settings.setModel(_provider, model, name: name),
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

  /// Asks for a model from [list], or a typed id like [example], and saves it
  /// with [save].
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
      showNotice('Enter the ${_provider.keyLabel} API key to list models');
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

  Widget _modelRow({
    required IconData icon,
    required String title,
    required String id,
    required String name,
    required bool loading,
    required VoidCallback onTap,
  }) => SettingsRow(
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
    final links = [
      (Symbols.key, 'Get an API key', _provider.keysUrl),
      (Symbols.bar_chart, 'Usage and billing', _provider.billingUrl),
    ];
    return Scaffold(
      appBar: AppBar(title: Text(_provider.title)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: [
          _KeyField(
            controller: _key,
            label: 'API key',
            onChanged: (key) => _settings.setKey(_provider, key),
          ),
          const SizedBox(height: 16),
          ListenableBuilder(
            listenable: _settings,
            builder: (context, _) => SettingsGroup([
              _modelRow(
                icon: Symbols.tune,
                title: 'Model',
                id: _settings.model(_provider),
                name: _settings.modelName(_provider),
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
              SettingsRow(
                icon: icon,
                title: label,
                trailing: const Icon(Symbols.open_in_new),
                onTap: () => openLink(url),
              ),
          ]),
          if (_provider != TextProvider.gemini)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                'Billed separately from a ${_provider.assistant} subscription.',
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

/// The main models, and the rest after "Show all models". Pops with a
/// [ModelInfo], or one with an empty id to type an id.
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
  static const _clipboard = MethodChannel('thoth/clipboard');

  /// True again whenever the field is emptied.
  bool _hidden = true;
  late bool _empty = widget.controller.text.trim().isEmpty;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTextChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTextChanged);
    super.dispose();
  }

  void _onTextChanged() {
    final empty = widget.controller.text.trim().isEmpty;
    if (empty == _empty) return;
    setState(() {
      _empty = empty;
      if (empty) _hidden = true;
    });
  }

  Future<void> _copy() async {
    final shown = await _clipboard.invokeMethod<bool>(
      'copySecret',
      widget.controller.text.trim(),
    );
    if (shown != true) showNotice('Copied the API key');
  }

  Future<void> _paste() async {
    final text = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
    if (text == null || text.isEmpty || !mounted) return;
    widget.controller.text = text;
    widget.onChanged(text);
  }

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
        suffixIcon: _empty
            ? IconButton(
                tooltip: 'Paste',
                icon: const Icon(Symbols.content_paste),
                onPressed: _paste,
              )
            : Row(
                mainAxisSize: .min,
                children: [
                  IconButton(
                    tooltip: 'Copy',
                    icon: const Icon(Symbols.content_copy),
                    onPressed: _copy,
                  ),
                  IconButton(
                    tooltip: _hidden ? 'Show' : 'Hide',
                    icon: Icon(
                      _hidden ? Symbols.visibility : Symbols.visibility_off,
                    ),
                    onPressed: () => setState(() => _hidden = !_hidden),
                  ),
                ],
              ),
      ),
      onChanged: widget.onChanged,
    );
  }
}
