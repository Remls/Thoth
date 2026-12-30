import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../session.dart';
import '../settings/settings_group.dart';
import '../ui/confirm_dialog.dart';
import 'import_options.dart';
import 'import_presets.dart';

/// Lists the import presets, to add, edit, star and delete them.
class ImportPresetsScreen extends StatelessWidget {
  const ImportPresetsScreen({super.key, required this.session});

  final Session session;

  ImportPresets get _presets => ImportPresets(session.settings);

  Future<void> _edit(BuildContext context, [ImportPreset? existing]) async {
    final preset = await Navigator.push<ImportPreset>(
      context,
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _PresetEditor(session: session, existing: existing),
      ),
    );
    if (preset != null) await _presets.put(preset, replacing: existing?.name);
  }

  Future<void> _delete(BuildContext context, ImportPreset preset) async {
    final starred = _presets.starred.isCalled(preset.name);
    final delete = await confirmAction(
      context,
      title: 'Delete ${preset.name}?',
      body: starred
          ? 'Imports will start with the built-in preset.'
          : 'This cannot be undone.',
      action: 'Delete',
      destructive: true,
    );
    if (delete) await _presets.remove(preset);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Import presets')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(context),
        icon: const Icon(Symbols.add),
        label: const Text('Add preset'),
      ),
      body: ListenableBuilder(
        listenable: session.settings,
        builder: (context, _) {
          final starred = _presets.starred;
          Widget row(ImportPreset preset, {bool builtIn = false}) {
            final isStarred = preset.isCalled(starred.name);
            return ListTile(
              leading: IconButton(
                tooltip: isStarred ? 'Default preset' : 'Make default',
                isSelected: isStarred,
                color: isStarred ? scheme.primary : null,
                icon: Icon(Symbols.star, fill: isStarred ? 1 : 0),
                onPressed: () {
                  if (!isStarred) _presets.star(preset);
                },
              ),
              title: Text(preset.name),
              subtitle: Text(planSummary(preset.plan)),
              onTap: builtIn ? null : () => _edit(context, preset),
              trailing: builtIn
                  ? null
                  : IconButton(
                      tooltip: 'Delete',
                      color: scheme.error,
                      icon: const Icon(Symbols.delete),
                      onPressed: () => _delete(context, preset),
                    ),
            );
          }

          return ListView(
            padding: const EdgeInsets.only(bottom: 88),
            children: [
              row(builtInPreset, builtIn: true),
              for (final preset in _presets.all) row(preset),
            ],
          );
        },
      ),
    );
  }
}

/// The form for a new preset, or for [existing]. Pops with the preset, or
/// null when cancelled.
class _PresetEditor extends StatefulWidget {
  const _PresetEditor({required this.session, this.existing});

  final Session session;
  final ImportPreset? existing;

  @override
  State<_PresetEditor> createState() => _PresetEditorState();
}

class _PresetEditorState extends State<_PresetEditor> {
  late final _name = TextEditingController(text: widget.existing?.name);
  late final _choices = ValueNotifier(widget.existing ?? builtInPreset);
  bool _tried = false;

  @override
  void dispose() {
    _name.dispose();
    _choices.dispose();
    super.dispose();
  }

  String? get _nameError {
    final name = _name.text;
    if (ImportPresets.nameProblem(name) case final problem?) return problem;
    final taken = ImportPresets(widget.session.settings).called(name);
    if (taken == null || taken.name == widget.existing?.name) return null;
    return 'Another preset has that name';
  }

  void _save() {
    if (_nameError != null) {
      setState(() => _tried = true);
      return;
    }
    Navigator.pop(context, _choices.value.copyWith(name: _name.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Add preset' : 'Edit preset'),
        actions: [TextButton(onPressed: _save, child: const Text('Save'))],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SettingsGroup(padding: const EdgeInsets.all(16), [
            TextField(
              controller: _name,
              autofocus: widget.existing == null,
              textCapitalization: .sentences,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                labelText: 'Name',
                errorText: _tried ? _nameError : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ]),
          const SizedBox(height: 12),
          ImportOptions(session: widget.session, choices: _choices),
        ],
      ),
    );
  }
}
