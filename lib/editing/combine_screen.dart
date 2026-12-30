import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../jobs/job.dart';
import '../jobs/job_progress_dialog.dart';
import '../recording/transcript_view.dart';
import '../session.dart';
import '../speakers/speakers.dart';
import '../subtitles/srt.dart';
import '../ui/form_parts.dart';
import '../ui/notice.dart';
import 'combine.dart';
import 'combine_mode_icon.dart';

const _newSpeaker = '\u0000new';

/// [files] with those in [ticked] moved to the top, each group in the order
/// it had. Unchanged when fewer than two are ticked.
List<File> tickedFirst(List<File> files, Set<String> ticked) =>
    ticked.length < 2
    ? files
    : [
        ...files.where((f) => ticked.contains(f.path)),
        ...files.where((f) => !ticked.contains(f.path)),
      ];

/// Chooses recordings from one folder, their order and how their speakers
/// line up, describes the outcome, and combines them. Pops with the combined
/// recording.
class CombineScreen extends StatefulWidget {
  const CombineScreen({
    super.key,
    required this.session,
    required this.folder,
    required this.preselected,
  });

  final Session session;
  final Directory folder;

  /// Paths of the recordings ticked when the screen opens.
  final Set<String> preselected;

  @override
  State<CombineScreen> createState() => _CombineScreenState();
}

class _CombineScreenState extends State<CombineScreen> {
  late final List<File> _files = tickedFirst(
    [for (final r in widget.session.library.recordingsIn(widget.folder)) r.file]
      ..sort(compareForCombining),
    widget.preselected,
  );
  late final Set<String> _selected = {...widget.preselected};
  final _durations = <String, double>{};

  /// The chosen recordings' transcripts and details, by path.
  final _loaded = <String, CombinePart>{};
  final _name = TextEditingController();
  bool _nameEdited = false;
  bool _loading = true;
  CombineMode _mode = CombineMode.append;

  /// The user's choices of combined speaker, by part path and part speaker.
  final _choices = <(String, String), String>{};

  @override
  void initState() {
    super.initState();
    _probe();
  }

  Future<void> _probe() async {
    for (final f in _files) {
      _durations[f.path] = await widget.session.media.duration(f) ?? 0;
    }
    if (mounted) _changeParts(() => _loading = false);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  List<CombinePart> get _parts => [
    for (final f in _files)
      if (_selected.contains(f.path))
        _loaded[f.path] ??= CombinePart.load(
          widget.session.library,
          f,
          _durations[f.path] ?? 0,
        ),
  ];

  /// Makes [change] to which recordings are combined or their order, and
  /// names the result after them unless the user has named it.
  void _changeParts(VoidCallback change) => setState(() {
    change();
    _suggestName();
  });

  void _suggestName() {
    final parts = _parts;
    if (!_nameEdited && parts.isNotEmpty) {
      _name.text = defaultCombinedName(parts);
    }
  }

  /// The default matching with the user's choices applied on top.
  SpeakerMapping _mapping(List<CombinePart> parts) {
    final mapping = defaultSpeakerMapping(parts);
    for (final (i, part) in parts.indexed) {
      for (final speaker in part.speakers) {
        final choice = _choices[(part.file.path, speaker)];
        if (choice == null) continue;
        mapping[i][speaker] = choice == _newSpeaker
            ? nextSpeakerId([for (final m in mapping) ...m.values])
            : choice;
      }
    }
    return mapping;
  }

  Future<void> _run() async {
    final session = widget.session;
    _loaded.clear();
    final parts = _parts;
    final mapping = _mode == CombineMode.mix
        ? const <Map<String, String>>[]
        : _mapping(parts);
    final library = session.library;
    if (blockedByJob(
      parts.any(
        (part) => session.recordingBusy(library.describe(part.file).relPath),
      ),
    )) {
      return;
    }
    final open = session.recording?.file.path;
    if (parts.any((part) => part.file.path == open)) await session.close();
    if (!mounted) return;

    final job = session.startCombine(parts, mapping, _name.text, mode: _mode);
    await showJobProgress(
      context,
      job,
      title: _mode == CombineMode.mix ? 'Mixing' : 'Combining',
    );
    if (!mounted) return;
    switch (job.state) {
      case JobState.done:
        Navigator.pop(context, job.result);
      default:
        showUnfinished(job, 'Combine');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Combine recordings')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final parts = _parts;
    final mixing = _mode == CombineMode.mix;
    final problems = combineProblems(parts, mode: _mode);
    final ready = problems.isEmpty;
    final mapping = ready && !mixing
        ? _mapping(parts)
        : const <Map<String, String>>[];
    final nameOk = _name.text.trim().isNotEmpty;

    return Scaffold(
      appBar: AppBar(title: const Text('Combine recordings')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const SectionHeading('How to combine'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<CombineMode>(
              segments: const [
                ButtonSegment(
                  value: CombineMode.append,
                  label: Text('One after another'),
                  icon: CombineModeIcon(CombineMode.append),
                ),
                ButtonSegment(
                  value: CombineMode.mix,
                  label: Text('Mixed together'),
                  icon: CombineModeIcon(CombineMode.mix),
                ),
              ],
              selected: {_mode},
              showSelectedIcon: false,
              onSelectionChanged: (modes) =>
                  setState(() => _mode = modes.single),
            ),
          ),
          SectionHeading(mixing ? 'Recordings' : 'Recordings, in order'),
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: (from, to) => _changeParts(() {
              _files.insert(to, _files.removeAt(from));
            }),
            children: [
              for (final (i, f) in _files.indexed)
                CheckboxListTile(
                  key: ValueKey(f.path),
                  dense: true,
                  controlAffinity: .leading,
                  value: _selected.contains(f.path),
                  title: Text(p.basename(f.path)),
                  subtitle: Text(formatClock(_durations[f.path] ?? 0)),
                  secondary: mixing
                      ? null
                      : ReorderableDragStartListener(
                          index: i,
                          child: const Icon(Symbols.drag_handle),
                        ),
                  onChanged: (on) => _changeParts(() {
                    on == true
                        ? _selected.add(f.path)
                        : _selected.remove(f.path);
                  }),
                ),
            ],
          ),
          for (final problem in problems)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Text(
                problem,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ),
          if (ready) ...[
            const SectionHeading('Name'),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                controller: _name,
                autocorrect: false,
                enableSuggestions: false,
                decoration: InputDecoration(
                  suffixText: combinedExtension(parts, _mode),
                ),
                onChanged: (_) => setState(() => _nameEdited = true),
              ),
            ),
            if (!mixing &&
                hasTranscripts(parts) &&
                mapping.any((m) => m.isNotEmpty)) ...[
              const SectionHeading('Speakers'),
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  'Check that each speaker in the later recordings is matched '
                  'to the right person.',
                ),
              ),
              ..._speakerRows(parts, mapping),
            ],
            const SectionHeading('What will happen'),
            for (final line in describeCombination(
              parts,
              mapping,
              _name.text.trim(),
              languageName: (code) =>
                  widget.session.languages.resolve(code).name,
              mode: _mode,
            ))
              BulletLine(line),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 24, 16, 0),
              child: FilledButton(
                onPressed: nameOk ? _run : null,
                child: Text(mixing ? 'Mix' : 'Combine'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _speakerRows(List<CombinePart> parts, SpeakerMapping mapping) {
    final names = combinedSpeakerNames(parts, mapping);
    final targets = {for (final m in mapping) ...m.values}.toList()
      ..sort(compareSpeakers);
    String label(String id) => speakerLabel(names, id);
    final rows = <Widget>[];
    for (final (i, part) in parts.indexed) {
      for (final speaker in part.speakers) {
        final target = mapping[i][speaker]!;
        rows.add(
          ListTile(
            dense: true,
            leading: CircleAvatar(
              radius: 8,
              backgroundColor: speakerColor(target),
            ),
            title: Text('${speakerLabel(part.names, speaker)} in ${part.name}'),
            subtitle: Text(
              part.sampleLine(speaker) ?? '',
              maxLines: 2,
              overflow: .ellipsis,
            ),
            trailing: i == 0
                ? Text(label(target))
                : DropdownButton<String>(
                    value: target,
                    items: [
                      for (final id in targets)
                        DropdownMenuItem(value: id, child: Text(label(id))),
                      const DropdownMenuItem(
                        value: _newSpeaker,
                        child: Text('New speaker'),
                      ),
                    ],
                    onChanged: (choice) => setState(() {
                      if (choice != null) {
                        _choices[(part.file.path, speaker)] = choice;
                      }
                    }),
                  ),
          ),
        );
      }
    }
    return rows;
  }
}
