import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../settings/settings_group.dart';
import '../ui/theme.dart';
import 'font_picker.dart';
import 'language_lookup.dart';
import 'languages.dart';

const _groupPadding = EdgeInsets.all(16);

const _sizes = [(1.0, 'Normal'), (1.15, 'Large'), (1.3, 'Larger')];

/// Opens the form for a new language, or for [existing], and stores the
/// result in [languages]. A new language gets [code] when given. Returns the
/// stored entry, or null when cancelled.
Future<Language?> showLanguageEditor(
  BuildContext context,
  LanguageList languages,
  LanguageLookup lookup, {
  Language? existing,
  String? code,
}) async {
  final language = await Navigator.push<Language>(
    context,
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => LanguageEditor(
        languages: languages,
        lookup: lookup,
        existing: existing,
        code: code,
      ),
    ),
  );
  if (language != null) languages.put(language);
  return language;
}

class LanguageEditor extends StatefulWidget {
  const LanguageEditor({
    super.key,
    required this.languages,
    required this.lookup,
    this.existing,
    this.code,
  });

  final LanguageList languages;
  final LanguageLookup lookup;
  final Language? existing;

  /// The code of a new language when it is already set, as for a code that
  /// recordings use.
  final String? code;

  @override
  State<LanguageEditor> createState() => _LanguageEditorState();
}

class _LanguageEditorState extends State<LanguageEditor> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _code = TextEditingController(
    text: widget.existing?.code ?? widget.code,
  );
  late final _script = TextEditingController(text: widget.existing?.script);
  late final _notes = TextEditingController(text: widget.existing?.notes);
  late bool _rtl = widget.existing?.rtl ?? false;
  late double _textScale = widget.existing?.textScale ?? 1.0;
  late bool _splitLines = widget.existing?.splitLines ?? true;
  late final _lineChars = TextEditingController(
    text: '${widget.existing?.lineChars ?? lineCharsFor(widget.code ?? '')}',
  );
  late String _font = widget.existing?.font ?? fontFor(widget.code ?? '');

  /// Whether the font was picked rather than set from the code.
  bool _fontPicked = false;

  /// Whether the line length was typed rather than set from the code.
  bool _lineCharsEdited = false;
  bool _tried = false;
  LanguageCatalog? _catalog;

  /// Whether the fields hold a lookup result for the name as typed.
  bool _picked = false;
  bool _asking = false;
  String? _lookupError;

  @override
  void initState() {
    super.initState();
    widget.lookup.catalog.then((c) {
      if (!mounted) return;
      setState(() => _catalog = c);
      if (widget.existing == null) {
        final code = widget.code;
        if (code == null) return;
        for (final e in c.entries) {
          if (e.code == code) _apply(e);
        }
      }
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _code.dispose();
    _script.dispose();
    _notes.dispose();
    _lineChars.dispose();
    super.dispose();
  }

  String get _codeText => widget.existing?.code ?? _code.text.trim();

  /// Sets the font and line length to the ones [_codeText] gets by default,
  /// unless they were picked or typed.
  void _followCode() {
    if (widget.existing != null) return;
    if (!_fontPicked) _font = fontFor(_codeText);
    if (!_lineCharsEdited) _lineChars.text = '${lineCharsFor(_codeText)}';
  }

  String? get _lineCharsError {
    if (!_splitLines) return null;
    final chars = int.tryParse(_lineChars.text.trim());
    return chars == null || chars < minLineChars || chars > maxLineChars
        ? 'Enter a number from $minLineChars to $maxLineChars'
        : null;
  }

  /// The language as the fields describe it.
  Language get _language => Language(
    code: _codeText,
    name: _name.text.trim(),
    script: _script.text.trim(),
    rtl: _rtl,
    textScale: _textScale,
    notes: _notes.text.trim(),
    splitLines: _splitLines,
    lineChars:
        int.tryParse(_lineChars.text.trim()) ??
        widget.existing?.lineChars ??
        lineCharsFor(_codeText),
    font: _font,
  );

  void _resetToDefault() {
    final d = withDefaults(_language);
    setState(() {
      _rtl = d.rtl;
      _textScale = d.textScale;
      _notes.text = d.notes;
      _splitLines = d.splitLines;
      _lineChars.text = '${d.lineChars}';
      _font = d.font;
    });
  }

  /// The language's name in its own script, or as typed when that is
  /// unknown.
  String get _sample {
    final code = _codeText;
    final native = _catalog?.entries
        .where((e) => e.code == code)
        .firstOrNull
        ?.native;
    return native == null || native.isEmpty ? _name.text.trim() : native;
  }

  Future<void> _pickFont() async {
    final catalog = await widget.lookup.fontCatalog;
    if (!mounted) return;
    final picked = await showFontPicker(
      context,
      language: _language,
      current: _font,
      sample: _sample.isEmpty ? 'Aa' : _sample,
      catalog: catalog,
      fonts: widget.lookup.fonts,
    );
    if (picked == null || !mounted) return;
    setState(() {
      _font = picked;
      _fontPicked = true;
    });
    widget.lookup.fonts.fetch([picked]);
  }

  /// The language's font: its name, how its download stands, and the
  /// language's own name drawn in it.
  Widget _fontRow(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fonts = widget.lookup.fonts;
    final sample = _sample;
    return ListenableBuilder(
      listenable: fonts,
      builder: (context, _) {
        final status = fontStatus(fonts, _font);
        return Column(
          crossAxisAlignment: .stretch,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Font'),
              subtitle: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: _font),
                    if (status case (final text, final failed))
                      TextSpan(
                        text: '\n$text',
                        style: TextStyle(
                          color: failed ? scheme.error : scheme.primary,
                        ),
                      ),
                  ],
                ),
              ),
              trailing: status?.$2 ?? false
                  ? IconButton(
                      tooltip: 'Download font again',
                      icon: const Icon(Symbols.refresh),
                      onPressed: () => fonts.fetch([_font]),
                    )
                  : const Icon(Symbols.chevron_right),
              onTap: _pickFont,
            ),
            if (sample.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  sample,
                  textDirection: _rtl ? .rtl : .ltr,
                  textScaler: TextScaler.linear(_textScale),
                  style: theme.textTheme.headlineSmall?.merge(
                    fontOf(_language),
                  ),
                ),
              ),
            const SizedBox(height: 16),
          ],
        );
      },
    );
  }

  String? get _nameError =>
      _name.text.trim().isEmpty ? 'Enter the language name' : null;

  bool get _codeLocked => widget.existing != null || widget.code != null;

  String? get _codeError {
    if (_codeLocked) return null;
    final code = _code.text.trim();
    if (!isValidLangCode(code)) {
      return 'Two or more lowercase letters, ideally the ISO code';
    }
    final taken = widget.languages[code];
    if (taken != null) return 'Already used by ${taken.name}';
    return null;
  }

  String? get _scriptError =>
      _script.text.trim().isEmpty ? 'Enter the script it is written in' : null;

  void _apply(LanguageSuggestion s) {
    setState(() {
      _name.text = s.name;
      _code.text = s.code;
      _script.text = s.script;
      _rtl = s.rtl;
      _picked = true;
      _followCode();
      _lookupError = null;
    });
  }

  Future<void> _askGemini() async {
    final name = _name.text.trim();
    FocusScope.of(context).unfocus();
    setState(() {
      _asking = true;
      _lookupError = null;
    });
    try {
      final found = await widget.lookup.askGemini(name);
      if (mounted) _apply(found);
    } on LookupException catch (e) {
      if (mounted) setState(() => _lookupError = e.message);
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  List<Widget> _suggestions(BuildContext context) {
    final name = _name.text.trim();
    if (_codeLocked || _picked || name.isEmpty) return const [];
    final theme = Theme.of(context);
    final matches = _catalog?.search(name) ?? const [];
    return [
      for (final m in matches)
        ListTile(
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          enabled: !widget.languages.contains(m.code),
          title: Text(
            m.native.isEmpty || m.native == m.name
                ? m.name
                : '${m.name} (${m.native})',
          ),
          subtitle: Text(
            '${m.code}, ${m.script}${m.rtl ? ', right to left' : ''}',
          ),
          trailing: widget.languages.contains(m.code)
              ? const Text('Added')
              : null,
          onTap: () => _apply(m),
        ),
      if (_asking)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 12),
          child: LinearProgressIndicator(),
        )
      else
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: _askGemini,
            icon: const Icon(Symbols.travel_explore, size: 18),
            label: Text(
              matches.isEmpty
                  ? 'Not in the built-in list. Ask Gemini'
                  : 'Not listed? Ask Gemini',
            ),
          ),
        ),
      if (_lookupError != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            _lookupError!,
            style: TextStyle(color: theme.colorScheme.error),
          ),
        ),
    ];
  }

  void _save() {
    if (_nameError != null ||
        _codeError != null ||
        _scriptError != null ||
        _lineCharsError != null) {
      setState(() => _tried = true);
      return;
    }
    Navigator.pop(context, _language);
  }

  @override
  Widget build(BuildContext context) {
    final sizes = [
      ..._sizes,
      if (!_sizes.any((s) => s.$1 == _textScale))
        (_textScale, '${(_textScale * 100).round()}%'),
    ];
    InputDecoration field(String label, String? error, {String? helper}) =>
        InputDecoration(
          border: const OutlineInputBorder(),
          labelText: label,
          helperText: helper,
          helperMaxLines: 3,
          errorText: _tried ? error : null,
        );
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Add language' : 'Edit language'),
        actions: [TextButton(onPressed: _save, child: const Text('Save'))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          const SettingsHeading('Language'),
          SettingsGroup(padding: _groupPadding, [
            TextField(
              controller: _name,
              autofocus: widget.existing == null,
              textCapitalization: .words,
              decoration: field('Name', _nameError),
              onChanged: (_) => setState(() {
                _picked = false;
                _lookupError = null;
              }),
            ),
            ..._suggestions(context),
            const SizedBox(height: 16),
            TextField(
              controller: _code,
              enabled: !_codeLocked,
              autocorrect: false,
              decoration: field(
                'Code',
                _codeError,
                helper: !_codeLocked
                    ? 'Stored with each recording. It cannot be changed later.'
                    : widget.existing == null
                    ? 'The code your recordings use.'
                    : 'Stored with each recording, so it cannot be changed.',
              ),
              onChanged: (_) => setState(_followCode),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _script,
              decoration: field('Script', _scriptError),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            Text('Direction', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(
                  value: false,
                  label: Text('Left to right'),
                  icon: Icon(Symbols.format_textdirection_l_to_r),
                ),
                ButtonSegment(
                  value: true,
                  label: Text('Right to left'),
                  icon: Icon(Symbols.format_textdirection_r_to_l),
                ),
              ],
              selected: {_rtl},
              onSelectionChanged: (s) => setState(() => _rtl = s.single),
            ),
          ]),
          const SettingsHeading('Display'),
          SettingsGroup(padding: _groupPadding, [
            _fontRow(context),
            Text('Text size', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            SegmentedButton<double>(
              showSelectedIcon: false,
              segments: [
                for (final (scale, label) in sizes)
                  ButtonSegment(
                    value: scale,
                    label: Text(label),
                    icon: Icon(
                      Symbols.match_case,
                      size: (14 + (scale - 1) / 0.15 * 4).clamp(12, 26),
                    ),
                  ),
              ],
              selected: {_textScale},
              onSelectionChanged: (s) => setState(() => _textScale = s.single),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Split long lines'),
              value: _splitLines,
              onChanged: (value) => setState(() => _splitLines = value),
            ),
            if (_splitLines) ...[
              const SizedBox(height: 8),
              TextField(
                controller: _lineChars,
                keyboardType: .number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: field('Characters per line', _lineCharsError),
                onChanged: (_) => setState(() => _lineCharsEdited = true),
              ),
            ],
          ]),
          const SettingsHeading('AI models'),
          SettingsGroup(padding: _groupPadding, [
            TextField(
              controller: _notes,
              minLines: 3,
              maxLines: 10,
              decoration: field(
                'Notes for the model (optional)',
                null,
                helper:
                    'Given to the model when transcribing, translating or '
                    'summarizing in this language.',
              ),
              onChanged: (_) => setState(() {}),
            ),
          ]),
          if (widget.existing != null && hasCustomSettings(_language)) ...[
            const SizedBox(height: 24),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _resetToDefault,
                    icon: const Icon(Symbols.restore_page),
                    label: const Text('Reset to default'),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
