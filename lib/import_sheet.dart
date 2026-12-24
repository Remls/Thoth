import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'craig.dart';
import 'import_plan.dart';
import 'job_panel.dart';
import 'languages.dart';
import 'library_actions.dart';
import 'link_field.dart';
import 'link_import.dart';
import 'quality_sheet.dart';
import 'session.dart';
import 'settings_group.dart';
import 'sheet.dart';
import 'srt.dart';
import 'text_generator.dart';
import 'video_downloader.dart';
import 'video_part.dart';
import 'video_quality.dart';

/// Where an import goes and what runs on it afterwards, with the link to
/// import and the name typed for it, if any, when the sheet asked for a
/// link.
typedef ImportChoice = ({
  Directory? folder,
  ImportPlan plan,
  CheckedLink? link,
  String name,
});

/// The import sheet's saved settings: the name of the folder, or null for
/// no folder, the plan, and the quality of downloads.
typedef SavedImport = ({String? folder, ImportPlan plan, VideoQuality quality});

/// The settings saved as [json], or null when none are or they cannot be
/// read.
SavedImport? readSavedImport(String? json) {
  if (json == null) return null;
  try {
    final map = jsonDecode(json);
    if (map is! Map) return null;
    final plan = ImportPlan.fromJson(map['plan']);
    if (plan == null) return null;
    final folder = map['folder'];
    return (
      folder: folder is String ? folder : null,
      plan: plan,
      quality: readQuality(map['quality']),
    );
  } on FormatException {
    return null;
  }
}

/// [folder], [plan] and [quality] as saved settings.
String savedImportJson(
  Directory? folder,
  ImportPlan plan, [
  VideoQuality quality = defaultQuality,
]) => jsonEncode({
  'folder': folder == null ? null : p.basename(folder.path),
  'plan': plan.toJson(),
  'quality': qualityJson(quality),
});

/// What the import sheet's button says for [plan].
String importButtonLabel(ImportPlan plan) {
  final steps = plan.steps;
  if (steps.isEmpty) return 'Import only';
  if (steps.length == 1) return 'Import and transcribe';
  return 'Import and run ${steps.length} steps';
}

/// Asks where to import to and which steps to run afterwards, under
/// [title] and [subtitle]. With [askLink], first asks for a link, starting
/// with [linkText], checks it, and asks for a name. Resolves to null when
/// cancelled.
Future<ImportChoice?> showImportSheet(
  BuildContext context,
  Session session, {
  required String title,
  String? subtitle,
  bool askLink = false,
  String linkText = '',
}) {
  return showSheet<ImportChoice>(
    context,
    builder: (_) => _ImportSheet(
      session: session,
      title: title,
      subtitle: subtitle,
      askLink: askLink,
      linkText: linkText,
    ),
  );
}

class _ImportSheet extends StatefulWidget {
  const _ImportSheet({
    required this.session,
    required this.title,
    required this.subtitle,
    required this.askLink,
    required this.linkText,
  });

  final Session session;
  final String title;
  final String? subtitle;

  final bool askLink;
  final String linkText;

  @override
  State<_ImportSheet> createState() => _ImportSheetState();
}

class _ImportSheetState extends State<_ImportSheet> {
  late final String? _transcription = _session.transcriptionSetupProblem;
  late final String? _text = TextGenerator.fromSettings(_session.settings).$2;
  late final _defaults = ImportPlan(
    transcribe: _transcription == null,
    lang: _session.transcribeLang,
  );
  late final SavedImport? _saved = readSavedImport(
    _session.settings.importSettings,
  );
  late ImportPlan _plan = switch (_saved) {
    final saved? => _usable(saved.plan),
    null => _defaults,
  };
  late Directory? _folder = _savedFolder(_saved?.folder);
  late final VideoQuality _defaultQuality = _session.settings.downloadQuality;
  late VideoQuality _quality = _saved?.quality ?? _defaultQuality;
  late bool _hasSaved = _saved != null;
  bool _save = false;

  /// The link to import, once it can be.
  CheckedLink? _link;

  /// The part of the linked video to import, or null for all of it.
  VideoPart? _part;

  /// The length of the linked video, when the link is one and says so.
  Duration? get _videoLength => _info?.duration;

  /// The details of the linked video, once they are read.
  final _details = ValueNotifier<VideoInfo?>(null);
  VideoInfo? get _info => _details.value;

  /// Whether the link has a quality to choose, or may have.
  bool get _asksQuality => switch (_link) {
    VideoLink(:final hasPicture) => hasPicture,
    ReadingLink() => true,
    _ => false,
  };
  final _name = TextEditingController();
  bool _nameEdited = false;
  late final _client = _session.httpClient();

  @override
  void dispose() {
    _name.dispose();
    _details.dispose();
    _client.close();
    super.dispose();
  }

  void _onLinkChecked(CheckedLink? link) {
    setState(() {
      _link = link;
      _part = null;
      _details.value = switch (link) {
        VideoLink(:final info) => info,
        _ => null,
      };
    });
    _suggestName();
  }

  /// Fills in a free name for the link in the folder chosen, unless the
  /// name has been typed over. Leaves it empty until the link is read.
  void _suggestName() {
    final link = _link;
    if (_nameEdited) return;
    _name.text = switch (link) {
      null || ReadingLink() => '',
      _ => _session.freeLinkImportName(
        _folder ?? _session.library.root,
        link.suggestedName,
      ),
    };
  }

  /// Why the name typed cannot be used, or null when it can or no link is
  /// ready yet.
  String? get _nameProblem {
    final name = _name.text.trim();
    if (_link == null || name.isEmpty) return null;
    return _session.newNameProblem(_folder ?? _session.library.root, name);
  }

  /// Whether the sheet has what it needs to start the import.
  bool get _ready => !widget.askLink || _link != null && _nameProblem == null;

  Session get _session => widget.session;
  LanguageList get _languages => _session.languages;

  /// The library folder called [name], or null when there is none.
  Directory? _savedFolder(String? name) {
    if (name == null) return null;
    final dir = Directory(p.join(_session.library.root.path, name));
    return dir.existsSync() ? dir : null;
  }

  /// [plan] without the languages no longer in the language list, and
  /// without transcription when it is not set up.
  ImportPlan _usable(ImportPlan plan) {
    List<String> known(List<String> codes) => [
      for (final code in codes)
        if (_languages.contains(code)) code,
    ];
    return plan.copyWith(
      transcribe: plan.transcribe && _transcription == null,
      lang: _languages.contains(plan.lang) ? plan.lang : _defaults.lang,
      translateInto: known(plan.translateInto),
      summarizeIn: known(plan.summarizeIn),
    );
  }

  bool get _atDefaults =>
      _folder == null && _plan == _defaults && _quality == _defaultQuality;

  /// Returns to the defaults and forgets the saved settings.
  void _reset() {
    unawaited(_session.settings.setImportSettings(null));
    setState(() {
      _plan = _defaults;
      _folder = null;
      _quality = _defaultQuality;
      _hasSaved = false;
      _save = false;
      _suggestName();
    });
  }

  void _remember() {
    if (!_save) return;
    unawaited(
      _session.settings.setImportSettings(
        _atDefaults ? null : savedImportJson(_folder, _plan, _quality),
      ),
    );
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
    setState(() {
      _folder = choice.folder;
      _suggestName();
    });
  }

  Future<void> _setTranslate(bool on) async {
    if (!on) return _set(_plan.copyWith(translate: false));
    final turnedOn = _plan.copyWith(translate: true);
    if (turnedOn.translations.isNotEmpty) return _set(turnedOn);
    final picked = await _pickLanguages(
      'Language',
      _translationChoices,
      const [],
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    _set(turnedOn.copyWith(translateInto: picked));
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

  String _langName(String code) => _languages.resolve(code).name;

  /// Asks for the languages to choose from [choices], starting with
  /// [chosen]. [fixed] stays chosen. Resolves to null when cancelled.
  Future<List<String>?> _pickLanguages(
    String title,
    List<String> choices,
    List<String> chosen, {
    Set<String> fixed = const {},
  }) {
    var picked = [...chosen];
    return showSheet<List<String>>(
      context,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) => SheetBody(
          title: title,
          children: [
            for (final code in choices)
              SheetOption(
                title: _langName(code),
                selected: fixed.contains(code) || picked.contains(code),
                onTap: fixed.contains(code)
                    ? null
                    : () => setSheet(
                        () => picked = picked.contains(code)
                            ? [
                                for (final c in picked)
                                  if (c != code) c,
                              ]
                            : [...picked, code],
                      ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
              child: FilledButton(
                onPressed: () => Navigator.pop(context, picked),
                child: const Text('Done'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The languages a translation can go into: every listed language but
  /// the spoken one.
  List<String> get _translationChoices => [
    for (final l in sortedLanguages(_languages.all))
      if (l.code != _plan.lang) l.code,
  ];

  Future<void> _pickTranslations() async {
    final picked = await _pickLanguages(
      'Language',
      _translationChoices,
      _plan.translateInto,
      fixed: {if (_plan.englishFirst) englishLang},
    );
    if (picked == null || !mounted) return;
    _set(_plan.copyWith(translateInto: picked));
  }

  Future<void> _pickSummaries() async {
    final picked = await _pickLanguages(
      'Language',
      _plan.summaryChoices,
      _plan.summarizeIn,
    );
    if (picked == null || !mounted) return;
    _set(_plan.copyWith(summarizeIn: picked));
  }

  Future<void> _pickSpokenLanguage() async {
    final code = await pickLanguage(
      context,
      _languages,
      _session.languageLookup,
      current: _plan.lang,
    );
    if (code == null || !mounted) return;
    _set(_plan.copyWith(lang: code));
  }

  /// Asks for a note called [title], starting from [text]. Resolves to null
  /// when cancelled.
  Future<String?> _editNote(String title, String hint, String text) {
    var typed = text;
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: double.maxFinite,
          child: ContextField(
            initialText: text,
            label: title,
            hint: hint,
            onChanged: (value) => typed = value,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, typed.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _pickPart(Duration length) async {
    final choice = await showDialog<({VideoPart? part})>(
      context: context,
      builder: (context) => _PartDialog(length: length, part: _part),
    );
    if (choice == null || !mounted) return;
    setState(() => _part = choice.part);
  }

  Future<void> _pickQuality() => pickQuality(
    context,
    quality: _quality,
    info: _details,
    part: _part,
    onChanged: (quality) => setState(() => _quality = quality),
  );

  /// Shows the options [build] makes for the step called [title], built
  /// again after each change.
  Future<void> _editStep(
    String title,
    List<Widget> Function(VoidCallback Function(Future<void> Function())) build,
  ) => showSheet<void>(
    context,
    builder: (context) => StatefulBuilder(
      builder: (context, setSheet) => SheetBody(
        title: title,
        children: build(
          (change) => () async {
            await change();
            if (context.mounted) setSheet(() {});
          },
        ),
      ),
    ),
  );

  Future<void> _editTranscribe() => _editStep(
    'Transcribe',
    (after) => [
      SheetOption(
        leading: const Icon(Symbols.language),
        title: 'Language',
        subtitle: _langName(_plan.lang),
        onTap: after(_pickSpokenLanguage),
      ),
      SheetOption(
        leading: const Icon(Symbols.sticky_note_2),
        title: 'Context',
        subtitle: _plan.context.isEmpty ? 'None' : _plan.context,
        onTap: after(() async {
          final text = await _editNote(
            'Context',
            'Names, topics or terms that come up',
            _plan.context,
          );
          if (text != null && mounted) _set(_plan.copyWith(context: text));
        }),
      ),
    ],
  );

  Future<void> _editTranslate() => _editStep(
    'Translate',
    (after) => [
      SheetOption(
        leading: const Icon(Symbols.language),
        title: 'Language',
        subtitle: _names(_plan.translations),
        onTap: after(_pickTranslations),
      ),
      SheetOption(
        leading: const Icon(Symbols.sticky_note_2),
        title: 'Instructions',
        subtitle: _plan.translateInstructions.isEmpty
            ? 'None'
            : _plan.translateInstructions,
        onTap: after(() async {
          final text = await _editNote(
            'Instructions',
            'Tone, names to keep, terms',
            _plan.translateInstructions,
          );
          if (text != null && mounted) {
            _set(_plan.copyWith(translateInstructions: text));
          }
        }),
      ),
    ],
  );

  Future<void> _editSummarize() => _editStep(
    'Summarize',
    (after) => [
      SheetOption(
        leading: const Icon(Symbols.language),
        title: 'Language',
        subtitle: _names(_summaries),
        onTap: after(_pickSummaries),
      ),
      SheetOption(
        leading: const Icon(Symbols.sticky_note_2),
        title: 'Instructions',
        subtitle: _plan.summaryInstructions.isEmpty
            ? 'None'
            : _plan.summaryInstructions,
        onTap: after(() async {
          final text = await _editNote(
            'Instructions',
            'Length, focus, format',
            _plan.summaryInstructions,
          );
          if (text != null && mounted) {
            _set(_plan.copyWith(summaryInstructions: text));
          }
        }),
      ),
    ],
  );

  /// The languages the summaries are written in.
  List<String> get _summaries => [
    for (final code in _plan.summaryChoices)
      if (_plan.summarizeIn.contains(code)) code,
  ];

  String _names(List<String> codes) =>
      codes.isEmpty ? 'None' : codes.map(_langName).join(', ');

  void _submit() {
    _remember();
    if (_link case ReadingLink(:final read)) read.taken = true;
    Navigator.pop<ImportChoice>(context, (
      folder: _folder,
      plan: _plan,
      link: switch (_link) {
        VideoLink(:final url, :final info) => VideoLink(
          url,
          info,
          part: _part,
          quality: _quality,
        ),
        ReadingLink(:final read) => ReadingLink(read, quality: _quality),
        final other => other,
      },
      name: _name.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = widget.subtitle;
    final folder = _folder;
    final translateLock = lockedReason(_plan, .translate, text: _text);
    final summarizeLock = lockedReason(_plan, .summarize, text: _text);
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
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                if (widget.askLink) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                    child: LinkField(
                      craig: CraigClient(_client),
                      downloader: _session.downloader,
                      text: widget.linkText,
                      onChecked: _onLinkChecked,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                    child: TextField(
                      controller: _name,
                      enabled: _link != null,
                      textCapitalization: .sentences,
                      decoration: InputDecoration(
                        labelText: 'Name',
                        hintText: _link is ReadingLink
                            ? 'From the video'
                            : _link?.suggestedName,
                        floatingLabelBehavior: _link == null ? null : .always,
                        errorText: _nameProblem,
                        border: const OutlineInputBorder(),
                        suffixText: switch (_link) {
                          VideoLink(:final url, :final info) => VideoLink(
                            url,
                            info,
                            quality: _quality,
                          ).ext,
                          ReadingLink() => null,
                          final link => link?.ext,
                        },
                        suffixStyle: theme.textTheme.bodyLarge?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      onChanged: (name) =>
                          setState(() => _nameEdited = name.trim().isNotEmpty),
                    ),
                  ),
                ],
                SettingsGroup([
                  if (_asksQuality)
                    _Row(
                      icon: Symbols.high_quality,
                      title: 'Quality',
                      value: qualityLabel(_quality, _info, _part),
                      onTap: _pickQuality,
                    ),
                  if (_videoLength case final length?)
                    _Row(
                      icon: Symbols.content_cut,
                      title: 'Part',
                      value: partLabel(_part, length),
                      onTap: () => _pickPart(length),
                    ),
                  _Row(
                    icon: Symbols.folder,
                    title: 'Folder',
                    value: folder == null
                        ? 'No folder'
                        : p.basename(folder.path),
                    page: true,
                    onTap: _pickFolder,
                  ),
                ]),
                const SizedBox(height: 12),
                SettingsGroup([
                  _StepRow(
                    icon: Symbols.subject,
                    title: 'Transcribe',
                    on: _plan.transcribe,
                    languages: _langName(_plan.lang),
                    note: _plan.context,
                    lockedReason: _transcription,
                    onChanged: (on) => _set(_plan.copyWith(transcribe: on)),
                    onEdit: _editTranscribe,
                  ),
                  _StepRow(
                    icon: Symbols.translate,
                    title: 'Translate',
                    on: _plan.translate,
                    languages: _names(_plan.translations),
                    note: _plan.translateInstructions,
                    lockedReason: translateLock,
                    onChanged: _setTranslate,
                    onEdit: _editTranslate,
                  ),
                  _StepRow(
                    icon: Symbols.summarize,
                    title: 'Summarize',
                    on: _plan.summarize,
                    languages: _names(_summaries),
                    note: _plan.summaryInstructions,
                    lockedReason: summarizeLock,
                    onChanged: _setSummarize,
                    onEdit: _editSummarize,
                  ),
                ]),
                if (!_atDefaults || _hasSaved)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: _reset,
                          child: const Text('Reset'),
                        ),
                        Expanded(
                          child: MergeSemantics(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: () => setState(() => _save = !_save),
                              child: Padding(
                                padding: const EdgeInsetsDirectional.only(
                                  start: 12,
                                  end: 8,
                                ),
                                child: Row(
                                  children: [
                                    const Expanded(
                                      child: Text(
                                        'Save these settings',
                                        textAlign: .end,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Switch(
                                      value: _save,
                                      onChanged: (on) =>
                                          setState(() => _save = on),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: FilledButton(
              onPressed: _ready ? _submit : null,
              child: Text(importButtonLabel(_plan)),
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of the import sheet: [title] with [value] below it.
class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    this.value,
    this.page = false,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String? value;
  final bool page;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: Icon(icon),
    title: Text(title),
    subtitle: value == null
        ? null
        : Text(value!, maxLines: 1, overflow: .ellipsis),
    trailing: page ? const Icon(Symbols.chevron_right) : null,
    onTap: onTap,
  );
}

/// A step's row in the import sheet. The switch turns the step on and off.
/// Tapping the row turns it on, or edits it when it is on. A row with a
/// [lockedReason] is greyed out and says why.
class _StepRow extends StatelessWidget {
  const _StepRow({
    required this.icon,
    required this.title,
    required this.on,
    required this.languages,
    required this.note,
    required this.lockedReason,
    required this.onChanged,
    required this.onEdit,
  });

  final IconData icon;
  final String title;
  final bool on;
  final String languages;
  final String note;
  final String? lockedReason;
  final ValueChanged<bool> onChanged;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final reason = lockedReason;
    final active = on && reason == null;
    final subtitle =
        reason ??
        (!on
            ? null
            : note.isEmpty
            ? languages
            : '$languages, with a note');
    return ListTile(
      enabled: reason == null,
      leading: Icon(icon),
      title: Text(title),
      subtitle: subtitle == null
          ? null
          : Text(
              subtitle,
              maxLines: reason == null ? 1 : 3,
              overflow: .ellipsis,
            ),
      trailing: Row(
        mainAxisSize: .min,
        children: [
          if (active)
            const SizedBox(height: 32, child: VerticalDivider(width: 24)),
          Semantics(
            label: title,
            child: Switch(
              value: active,
              onChanged: reason == null ? onChanged : null,
            ),
          ),
        ],
      ),
      onTap: active ? onEdit : () => onChanged(true),
    );
  }
}

/// Asks which part of a video [length] long to import, starting from
/// [part]. Pops with the part chosen, null for the whole video.
class _PartDialog extends StatefulWidget {
  const _PartDialog({required this.length, required this.part});

  final Duration length;
  final VideoPart? part;

  @override
  State<_PartDialog> createState() => _PartDialogState();
}

class _PartDialogState extends State<_PartDialog> {
  late final _from = TextEditingController(
    text: partFieldText(widget.part?.start),
  );
  late final _to = TextEditingController(text: partFieldText(widget.part?.end));
  String? _problem;

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  void _save() {
    final read = readPart(_from.text, _to.text, widget.length);
    if (read.problem != null) {
      setState(() => _problem = read.problem);
      return;
    }
    Navigator.pop(context, (part: read.part));
  }

  Widget _field(TextEditingController controller, String label, String hint) =>
      Expanded(
        child: TextField(
          controller: controller,
          keyboardType: .datetime,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            floatingLabelBehavior: .always,
            border: const OutlineInputBorder(),
          ),
          onChanged: (_) => setState(() => _problem = null),
          onSubmitted: (_) => _save(),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Part'),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            Row(
              children: [
                _field(_from, 'From', '0:00'),
                const SizedBox(width: 12),
                _field(
                  _to,
                  'To',
                  formatClock(widget.length.inMilliseconds / 1000),
                ),
              ],
            ),
            if (_problem case final problem?)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  problem,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(
                'The cut is not exact. It can land a few seconds off these '
                "times. Use it to save data when you don't need the whole "
                'video.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, (part: null)),
          child: const Text('Whole video'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
