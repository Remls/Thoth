import 'dart:async';
import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../export/video_part.dart';
import '../library/library_actions.dart';
import '../session.dart';
import '../subtitles/srt.dart';
import '../ui/confirm_dialog.dart';
import '../ui/notice.dart';
import '../ui/sheet.dart';
import 'craig.dart';
import 'import_options.dart';
import 'import_plan.dart';
import 'import_presets.dart';
import 'link_field.dart';
import 'link_import.dart';
import 'video_downloader.dart';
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
  late final _presets = ImportPresets(_session.settings);

  /// The settings chosen, called what the preset they came from is called.
  late final _choices = ValueNotifier(_presets.starred);

  /// The folder the name was last suggested for.
  String? _folderName;

  VideoQuality get _quality =>
      _choices.value.quality ?? _session.settings.downloadQuality;

  Directory? get _folder => switch (_choices.value.folder) {
    null => null,
    final name => Directory(p.join(_session.library.root.path, name)),
  };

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
  void initState() {
    super.initState();
    _folderName = _choices.value.folder;
    _choices.addListener(_onChosen);
  }

  /// Shows the settings chosen, and suggests a name again when the folder
  /// is another one.
  void _onChosen() => setState(() {
    if (_choices.value.folder == _folderName) return;
    _folderName = _choices.value.folder;
    _suggestName();
  });

  @override
  void dispose() {
    _name.dispose();
    _choices.dispose();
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
      _ => _session.linkImports.freeName(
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
    return _session.linkImports.newNameProblem(
      _folder ?? _session.library.root,
      name,
    );
  }

  /// Whether the sheet has what it needs to start the import.
  bool get _ready => !widget.askLink || _link != null && _nameProblem == null;

  Session get _session => widget.session;

  Future<void> _pickPreset() async {
    final starred = _presets.starred;
    final picked = await showSheet<ImportPreset>(
      context,
      builder: (context) => SheetBody(
        title: 'Load preset',
        children: [
          for (final preset in [
            if (starred == builtInPreset) builtInPreset,
            ..._presets.all,
          ])
            SheetOption(
              leading: Icon(
                Symbols.star,
                fill: preset.isCalled(starred.name) ? 1 : 0,
              ),
              title: preset.name,
              subtitle: planSummary(preset.plan),
              selected:
                  preset.isCalled(_choices.value.name) &&
                  preset.sameAs(_choices.value),
              onTap: () => Navigator.pop(context, preset),
            ),
        ],
      ),
    );
    if (picked != null && mounted) _choices.value = picked;
  }

  Future<void> _savePreset() async {
    final typed = await promptName(
      context,
      title: 'Save preset',
      action: 'Save',
      initial: builtInPreset.isCalled(_choices.value.name)
          ? ''
          : _choices.value.name,
    );
    if (typed == null || !mounted) return;
    final name = typed.trim();
    if (ImportPresets.nameProblem(name) case final problem?) {
      showNotice(problem);
      return;
    }
    if (_presets.called(name) case final old?) {
      final replace = await confirmAction(
        context,
        title: 'Replace ${old.name}?',
        body: 'Its settings change to the ones chosen here.',
        action: 'Replace',
        destructive: true,
      );
      if (!replace || !mounted) return;
    }
    final preset = _choices.value.copyWith(name: name);
    await _presets.put(preset);
    if (!mounted) return;
    _choices.value = preset;
    showNotice('Saved $name');
  }

  Future<void> _pickPart(Duration length) async {
    final choice = await showDialog<({VideoPart? part})>(
      context: context,
      builder: (context) => _PartDialog(length: length, part: _part),
    );
    if (choice == null || !mounted) return;
    setState(() => _part = choice.part);
  }

  void _submit() {
    if (_link case ReadingLink(:final read)) read.taken = true;
    Navigator.pop<ImportChoice>(context, (
      folder: _folder,
      plan: _session.settledPlan(_choices.value.plan),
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
    final starred = _presets.starred;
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
                ImportOptions(
                  session: _session,
                  choices: _choices,
                  asksQuality: _asksQuality,
                  details: _details,
                  part: _part,
                  partRow: switch (_videoLength) {
                    null => null,
                    final length => OptionRow(
                      icon: Symbols.content_cut,
                      title: 'Part',
                      value: partLabel(_part, length),
                      onTap: () => _pickPart(length),
                    ),
                  },
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: .start,
                  children: [
                    for (final (icon, label, onPressed) in [
                      (
                        Symbols.restart_alt,
                        'Reset to default',
                        starred.sameAs(_choices.value)
                            ? null
                            : () => _choices.value = starred,
                      ),
                      (
                        Symbols.bookmarks,
                        'Load preset',
                        _presets.all.isEmpty ? null : _pickPreset,
                      ),
                      (Symbols.bookmark_add, 'Save preset', _savePreset),
                    ])
                      Expanded(
                        child: SheetAction(
                          icon: icon,
                          label: label,
                          onPressed: onPressed,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: FilledButton(
              onPressed: _ready ? _submit : null,
              child: Text(
                importButtonLabel(_session.settledPlan(_choices.value.plan)),
              ),
            ),
          ),
        ],
      ),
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
