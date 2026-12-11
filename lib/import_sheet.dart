import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'craig.dart';
import 'craig_import.dart';
import 'craig_import_dialog.dart';
import 'import_plan.dart';
import 'job_panel.dart';
import 'languages.dart';
import 'library_actions.dart';
import 'link_field.dart';
import 'session.dart';
import 'sheet.dart';
import 'text_generator.dart';

/// Where an import goes and what runs on it afterwards, with the link to
/// import and the name to give it when the sheet asked for a link.
typedef ImportChoice = ({
  Directory? folder,
  ImportPlan plan,
  CheckedLink? link,
  String name,
});

/// What the import sheet's button says for [plan].
String importButtonLabel(ImportPlan plan) {
  final steps = plan.steps;
  if (steps.isEmpty) return 'Import only';
  if (steps.length == 1) return 'Import and transcribe';
  return 'Import and run ${steps.length} steps';
}

/// Asks where to import to and which steps to run afterwards, under
/// [title] and [subtitle]. With [craig], first asks for a link, starting
/// with [linkText], checks it with [craig], and asks for a name. Resolves
/// to null when cancelled.
Future<ImportChoice?> showImportSheet(
  BuildContext context,
  Session session, {
  required String title,
  String? subtitle,
  CraigClient? craig,
  String linkText = '',
}) {
  return showSheet<ImportChoice>(
    context,
    builder: (_) => _ImportSheet(
      session: session,
      title: title,
      subtitle: subtitle,
      craig: craig,
      linkText: linkText,
    ),
  );
}

class _ImportSheet extends StatefulWidget {
  const _ImportSheet({
    required this.session,
    required this.title,
    required this.subtitle,
    required this.craig,
    required this.linkText,
  });

  final Session session;
  final String title;
  final String? subtitle;

  /// Checks the link, when the sheet asks for one.
  final CraigClient? craig;
  final String linkText;

  @override
  State<_ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends State<_ImportSheet> {
  late final String? _transcription = _session.transcriptionSetupProblem;
  late final String? _text = TextGenerator.fromSettings(_session.settings).$2;
  late ImportPlan _plan = ImportPlan(
    transcribe: _transcription == null,
    lang: _session.transcribeLang,
  );
  late Directory? _folder = _openFolder();

  /// The link to import, once it has been checked.
  CheckedLink? _link;
  final _name = TextEditingController();
  bool _nameEdited = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _onLinkChecked(CheckedLink? link) {
    setState(() => _link = link);
    if (link != null && !_nameEdited) {
      _name.text = craigRecordingName(link.info.startTime);
    }
  }

  /// Why the name typed cannot be used, or null when it can or no link is
  /// ready yet.
  String? get _nameProblem {
    final name = _name.text.trim();
    if (_link == null || name.isEmpty) return null;
    return _session.craigImportProblem(_folder ?? _session.library.root, name);
  }

  /// Whether the sheet has what it needs to start the import.
  bool get _ready =>
      widget.craig == null ||
      _link != null && _name.text.trim().isNotEmpty && _nameProblem == null;

  Session get _session => widget.session;
  LanguageList get _languages => _session.languages;

  /// The folder of the open recording, or null when none is open or it is
  /// in no folder.
  Directory? _openFolder() {
    final open = _session.recording?.file.parent;
    final root = _session.library.root;
    return open == null || open.path == root.path ? null : open;
  }

  void _set(ImportPlan plan) => setState(() => _plan = plan);

  Future<void> _pickFolder() async {
    final choice = await pickFolder(
      context,
      _session.library,
      title: 'Folder',
      action: 'Choose',
      initial: _folder,
    );
    if (choice == null || !mounted) return;
    setState(() => _folder = choice.folder);
  }

  /// Asks for one more language to translate into. Resolves to whether one
  /// was added.
  Future<bool> _addTranslation() async {
    final code = await pickLanguage(
      context,
      _languages,
      _session.languageLookup,
      exclude: {
        _plan.lang,
        if (_plan.englishFirst) englishLang,
        ..._plan.translateInto,
      },
    );
    if (code == null || !mounted) return false;
    _set(
      _plan.copyWith(
        translate: true,
        translateInto: [..._plan.translateInto, code],
      ),
    );
    return true;
  }

  Future<void> _setTranslate(bool on) async {
    if (!on) return _set(_plan.copyWith(translate: false));
    final turnedOn = _plan.copyWith(translate: true);
    if (turnedOn.translations.isNotEmpty) return _set(turnedOn);
    await _addTranslation();
  }

  void _setSummarize(bool on) {
    if (!on) return _set(_plan.copyWith(summarize: false));
    final choices = _plan.summaryChoices;
    final kept = [
      for (final code in _plan.summarizeIn)
        if (choices.contains(code)) code,
    ];
    final preferred = _session.settings.translateLang;
    _set(
      _plan.copyWith(
        summarize: true,
        summarizeIn: kept.isNotEmpty
            ? kept
            : [choices.contains(preferred) ? preferred : _plan.lang],
      ),
    );
  }

  void _toggleSummary(String code) {
    final chosen = _plan.summarizeIn;
    _set(
      _plan.copyWith(
        summarizeIn: chosen.contains(code)
            ? [
                for (final c in chosen)
                  if (c != code) c,
              ]
            : [...chosen, code],
      ),
    );
  }

  String _langName(String code) => _languages.resolve(code).name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = widget.subtitle;
    final folder = _folder;
    final craig = widget.craig;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: .min,
        crossAxisAlignment: .stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
            child: Column(
              crossAxisAlignment: .start,
              children: [
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: theme.textTheme.titleLarge,
                ),
                if (subtitle != null)
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
              children: [
                if (craig != null) ...[
                  const SizedBox(height: 4),
                  LinkField(
                    craig: craig,
                    text: widget.linkText,
                    onChecked: _onLinkChecked,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _name,
                    enabled: _link != null,
                    textCapitalization: .sentences,
                    decoration: InputDecoration(
                      labelText: 'Name',
                      errorText: _nameProblem,
                      border: const OutlineInputBorder(),
                      suffixText: craigImportExt,
                      suffixStyle: theme.textTheme.bodyLarge?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    onChanged: (_) => setState(() => _nameEdited = true),
                  ),
                  const SizedBox(height: 12),
                ],
                Row(
                  children: [
                    Text('Folder', style: theme.textTheme.labelLarge),
                    const SizedBox(width: 12),
                    Flexible(
                      child: PickerButton(
                        label: folder == null
                            ? 'No folder'
                            : p.basename(folder.path),
                        onPressed: _pickFolder,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _StepCard(
                  title: 'Transcribe',
                  on: _plan.transcribe,
                  lockedReason: _transcription,
                  onChanged: (on) => _set(_plan.copyWith(transcribe: on)),
                  children: [
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: LanguageDropdown(
                        languages: _languages,
                        lookup: _session.languageLookup,
                        value: _plan.lang,
                        onChanged: (code) => _set(_plan.copyWith(lang: code)),
                      ),
                    ),
                    ContextField(
                      initialText: _plan.context,
                      onChanged: (text) =>
                          _plan = _plan.copyWith(context: text),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _StepCard(
                  title: 'Translate',
                  on: _plan.transcribe && _plan.translate && _text == null,
                  lockedReason: lockedReason(_plan, .translate, text: _text),
                  onChanged: _setTranslate,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final (i, code) in _plan.translations.indexed)
                          if (code == englishLang && _plan.englishFirst)
                            Tooltip(
                              message: 'English is translated first',
                              child: Chip(
                                avatar: const Icon(Symbols.lock, size: 16),
                                label: Text('${i + 1}  ${_langName(code)}'),
                              ),
                            )
                          else
                            InputChip(
                              label: Text('${i + 1}  ${_langName(code)}'),
                              onDeleted: () => _set(
                                _plan.copyWith(
                                  translateInto: [
                                    for (final c in _plan.translateInto)
                                      if (c != code) c,
                                  ],
                                ),
                              ),
                            ),
                        ActionChip(
                          avatar: const Icon(Symbols.add, size: 16),
                          label: const Text('Add'),
                          onPressed: _addTranslation,
                        ),
                      ],
                    ),
                    ContextField(
                      initialText: _plan.translateInstructions,
                      label: 'Instructions (optional)',
                      hint: 'Tone, names to keep, terms',
                      onChanged: (text) =>
                          _plan = _plan.copyWith(translateInstructions: text),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                _StepCard(
                  title: 'Summarize',
                  on: _plan.transcribe && _plan.summarize && _text == null,
                  lockedReason: lockedReason(_plan, .summarize, text: _text),
                  onChanged: _setSummarize,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      children: [
                        for (final code in _plan.summaryChoices)
                          FilterChip(
                            label: Text(_langName(code)),
                            selected: _plan.summarizeIn.contains(code),
                            onSelected: (_) => _toggleSummary(code),
                          ),
                      ],
                    ),
                    ContextField(
                      initialText: _plan.summaryInstructions,
                      label: 'Instructions (optional)',
                      hint: 'Length, focus, format',
                      onChanged: (text) =>
                          _plan = _plan.copyWith(summaryInstructions: text),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
            child: Row(
              mainAxisAlignment: .end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _ready
                      ? () => Navigator.pop<ImportChoice>(context, (
                          folder: _folder,
                          plan: _plan,
                          link: _link,
                          name: _name.text.trim(),
                        ))
                      : null,
                  child: Text(importButtonLabel(_plan)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One step of the import sheet: its [title] and a switch, with [children]
/// below while it is [on]. A step with a [lockedReason] is greyed out and
/// says why when it is tapped.
class _StepCard extends StatefulWidget {
  const _StepCard({
    required this.title,
    required this.on,
    required this.onChanged,
    required this.children,
    this.lockedReason,
  });

  final String title;
  final bool on;
  final ValueChanged<bool> onChanged;
  final List<Widget> children;
  final String? lockedReason;

  @override
  State<_StepCard> createState() => _StepCardState();
}

class _StepCardState extends State<_StepCard> {
  final _reason = GlobalKey<TooltipState>();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final locked = widget.lockedReason != null;
    final header = Row(
      children: [
        Expanded(
          child: Text(
            widget.title,
            style: theme.textTheme.titleMedium?.copyWith(
              color: locked ? scheme.onSurface.withValues(alpha: 0.38) : null,
            ),
          ),
        ),
        Switch(value: widget.on, onChanged: locked ? null : widget.onChanged),
      ],
    );
    return Material(
      color: locked ? scheme.surfaceContainerHighest : scheme.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      clipBehavior: .antiAlias,
      child: InkWell(
        onTap: locked
            ? () => _reason.currentState?.ensureTooltipVisible()
            : null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
          child: Column(
            crossAxisAlignment: .stretch,
            children: [
              if (locked)
                Tooltip(
                  key: _reason,
                  message: widget.lockedReason,
                  triggerMode: .manual,
                  child: header,
                )
              else
                header,
              if (widget.on && !locked)
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8, bottom: 12),
                  child: Column(
                    crossAxisAlignment: .stretch,
                    spacing: 12,
                    children: widget.children,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
