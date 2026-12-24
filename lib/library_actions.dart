import 'dart:async';
import 'dart:io';

import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'backup_section.dart';
import 'import_presets.dart';
import 'import_sheet.dart';
import 'library.dart';
import 'notice.dart';
import 'session.dart';
import 'trash.dart';
import 'unknown_languages.dart';

/// Asks for a name. Resolves to null when cancelled.
Future<String?> promptName(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
}) {
  final controller = TextEditingController(text: initial)
    ..selection = TextSelection(baseOffset: 0, extentOffset: initial.length);
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        controller: controller,
        autofocus: true,
        autocorrect: false,
        enableSuggestions: false,
        onSubmitted: (value) => Navigator.pop(context, value),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, controller.text),
          child: Text(action),
        ),
      ],
    ),
  );
}

/// A destination chosen in [pickFolder]: an existing folder, or the root
/// when [folder] is null.
class FolderChoice {
  const FolderChoice(this.folder);

  final Directory? folder;
}

/// Lets the user choose a folder, the root ("No folder"), or a new folder,
/// starting from [initial], which may not exist. A new folder is made only
/// when [create] is set. Resolves to null when cancelled.
Future<FolderChoice?> pickFolder(
  BuildContext context,
  Library library, {
  required String title,
  required String action,
  Directory? initial,
  bool create = true,
}) async {
  final folders = library.folders();
  final missing = initial != null && !initial.existsSync() ? initial : null;
  var selected = initial?.path;
  var creating = false;
  final newName = TextEditingController();

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) {
        Widget option(
          String label,
          IconData icon,
          bool chosen,
          VoidCallback onTap,
        ) {
          return ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              chosen
                  ? Symbols.radio_button_checked
                  : Symbols.radio_button_unchecked,
              fill: chosen ? 1 : 0,
            ),
            title: Text(label),
            trailing: Icon(icon, size: 18),
            onTap: () => setDialogState(onTap),
          );
        }

        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                option(
                  'No folder',
                  Symbols.folder_off,
                  !creating && selected == null,
                  () {
                    creating = false;
                    selected = null;
                  },
                ),
                for (final folder in folders)
                  option(
                    p.basename(folder.path),
                    Symbols.folder,
                    !creating && selected == folder.path,
                    () {
                      creating = false;
                      selected = folder.path;
                    },
                  ),
                if (missing != null)
                  option(
                    '${p.basename(missing.path)} (new folder)',
                    Symbols.create_new_folder,
                    !creating && selected == missing.path,
                    () {
                      creating = false;
                      selected = missing.path;
                    },
                  ),
                option(
                  'New folder',
                  Symbols.create_new_folder,
                  creating,
                  () => creating = true,
                ),
                if (creating)
                  TextField(
                    controller: newName,
                    autofocus: true,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(labelText: 'Folder name'),
                  ),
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
              child: Text(action),
            ),
          ],
        );
      },
    ),
  );
  if (confirmed != true || !context.mounted) return null;
  try {
    if (creating) {
      return FolderChoice(
        create
            ? library.createFolder(newName.text)
            : library.folderCalled(newName.text),
      );
    }
    return FolderChoice(selected == null ? null : Directory(selected!));
  } on LibraryException catch (e) {
    showNotice(e.message);
    return null;
  }
}

/// A file to import, with the name it should get when that differs from the
/// file's own.
typedef ImportSource = ({File file, String name});

/// Restores each zip in [given] as a backup, then copies the rest into a
/// folder the user chooses, starts the steps they chose on each, and opens
/// the first one.
Future<void> importSources(
  BuildContext context,
  Session session,
  List<ImportSource> given,
) async {
  bool isZip(ImportSource s) => p.extension(s.name).toLowerCase() == '.zip';
  for (final zip in given.where(isZip)) {
    if (!context.mounted) return;
    await restoreZip(context, session, zip.file.path, askLanguages: false);
  }
  if (given.any(isZip) && context.mounted) {
    await askForUnknownLanguages(context, session);
  }
  final sources = [
    for (final s in given)
      if (!isZip(s)) s,
  ];
  if (sources.isEmpty || !context.mounted) return;
  final library = session.library;
  final media = [
    for (final s in sources)
      if (library.isMediaName(s.name)) s,
  ];
  if (media.isEmpty) {
    showNotice('No audio, video or zip files to import');
    return;
  }
  final choice = await showImportSheet(
    context,
    session,
    title: media.length == 1
        ? 'Import ${media.single.name}'
        : 'Import ${media.length} files',
    subtitle: media.length == 1
        ? null
        : [for (final s in media) s.name].join(', '),
  );
  if (choice == null || !context.mounted) return;

  final progress = ValueNotifier(0);
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => PopScope(
      canPop: false,
      child: AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 24),
            ValueListenableBuilder(
              valueListenable: progress,
              builder: (context, done, _) =>
                  Text('Importing ${done + 1} of ${media.length}'),
            ),
          ],
        ),
      ),
    ),
  );
  final imported = <File>[];
  String? failure;
  try {
    for (final (i, source) in media.indexed) {
      progress.value = i;
      imported.add(
        await library.importFile(source.file, choice.folder, name: source.name),
      );
    }
  } on LibraryException catch (e) {
    failure = e.message;
  } on FileSystemException catch (e) {
    failure = 'Import failed: ${e.osError?.message ?? e.message}';
  }
  if (!context.mounted) return;
  Navigator.of(context, rootNavigator: true).pop();

  for (final file in imported) {
    session.imports.add(library.describe(file).relPath, choice.plan);
  }
  if (imported.isNotEmpty) {
    await session.open(library.describe(imported.first));
  }
  if (!context.mounted) return;
  final skipped = sources.length - media.length;
  showNotice(
    failure ??
        'Imported ${imported.length} '
            '${imported.length == 1 ? 'file' : 'files'}'
            '${skipped > 0 ? ', skipped $skipped that are not audio or video' : ''}',
  );
}

Future<void> createFolder(BuildContext context, Session session) async {
  final name = await promptName(context, title: 'New folder', action: 'Create');
  if (name == null || !context.mounted) return;
  try {
    session.library.createFolder(name);
  } on LibraryException catch (e) {
    showNotice(e.message);
  }
}

bool _blockedByJob(BuildContext context, bool busy) {
  if (busy) showNotice('Wait for the running job to finish');
  return busy;
}

Future<void> renameRecording(
  BuildContext context,
  Session session,
  Recording recording,
) async {
  if (_blockedByJob(context, session.recordingBusy(recording.relPath))) return;
  final name = await promptName(
    context,
    title: 'Rename recording',
    action: 'Rename',
    initial: recording.name,
  );
  if (name == null || !context.mounted) return;
  try {
    final renamed = session.library.renameRecording(recording.file, name);
    session.imports.moved(
      recording.relPath,
      session.library.describe(renamed).relPath,
    );
    if (session.recording?.relPath == recording.relPath) {
      await session.reopenAt(renamed);
    }
  } on LibraryException catch (e) {
    showNotice(e.message);
  }
}

/// What a move or trash of several recordings left where they were: [busy]
/// with a job running, and [taken] whose name is in use at the destination.
/// Null when it left none.
String? skippedDetail({int busy = 0, int taken = 0}) {
  final parts = [
    if (busy > 0) '${recordingCount(busy)} with a running job',
    if (taken > 0) '${recordingCount(taken)} whose name is taken there',
  ];
  return parts.isEmpty ? null : 'Skipped ${parts.join(' and ')}';
}

/// "[name]" for one recording, else the count of [recordings].
String _named(List<Recording> recordings) => recordings.length == 1
    ? recordings.single.name
    : recordingCount(recordings.length);

/// Asks for a folder and moves [recordings] there, leaving out those with a
/// running job or whose name is taken. Resolves to false when nothing was
/// done.
Future<bool> moveRecordings(
  BuildContext context,
  Session session,
  List<Recording> recordings,
) async {
  bool busy(Recording r) => session.recordingBusy(r.relPath);
  if (_blockedByJob(context, recordings.every(busy))) return false;
  final library = session.library;
  final parents = {for (final r in recordings) r.file.parent.path};
  final choice = await pickFolder(
    context,
    library,
    title: 'Move ${_named(recordings)}',
    action: 'Move',
    initial: parents.length > 1 || parents.single == library.root.path
        ? null
        : Directory(parents.single),
  );
  if (choice == null || !context.mounted) return false;
  final to = choice.folder ?? library.root;
  var moved = 0;
  var skipped = 0;
  var taken = 0;
  for (final recording in recordings) {
    if (recording.file.parent.path == to.path) continue;
    if (busy(recording)) {
      skipped++;
      continue;
    }
    final File file;
    try {
      file = library.moveRecording(recording.file, choice.folder);
    } on LibraryException catch (e) {
      if (recordings.length == 1) showNotice(e.message);
      taken++;
      continue;
    }
    moved++;
    session.imports.moved(recording.relPath, library.describe(file).relPath);
    if (session.recording?.relPath == recording.relPath) {
      await session.reopenAt(file);
    }
  }
  if (recordings.length > 1 && moved + skipped + taken > 0) {
    final name = choice.folder == null
        ? looseSectionTitle
        : p.basename(to.path);
    showNotice(
      moved == 0
          ? 'Nothing was moved'
          : 'Moved ${recordingCount(moved)} to $name',
      detail: skippedDetail(busy: skipped, taken: taken),
    );
  }
  return true;
}

/// Moves [recordings] to the trash, leaving out those with a running job,
/// and offers to undo it. Resolves to false when nothing was done.
Future<bool> trashRecordings(
  BuildContext context,
  Session session,
  List<Recording> recordings,
  VoidCallback onChanged,
) async {
  bool busy(Recording r) => session.recordingBusy(r.relPath);
  if (_blockedByJob(context, recordings.every(busy))) return false;
  final trash = Trash(session.library);
  final trashed = <Recording>[];
  final slots = <String>{};
  for (final recording in recordings) {
    if (busy(recording)) continue;
    if (session.recording?.relPath == recording.relPath) await session.close();
    slots.add(trash.trashRecording(recording.file).path);
    trashed.add(recording);
    session.imports.moved(recording.relPath, null);
  }
  if (!context.mounted) return true;
  showNotice(
    'Moved ${_named(trashed)} to trash',
    detail: skippedDetail(busy: recordings.length - trashed.length),
    action: (
      label: 'Undo',
      onPressed: () {
        for (final item in trash.items()) {
          if (slots.contains(item.dir.path)) trash.restore(item);
        }
        onChanged();
      },
    ),
  );
  return true;
}

Future<void> renameFolder(
  BuildContext context,
  Session session,
  Directory folder,
) async {
  if (_blockedByJob(context, session.folderBusy(folder))) return;
  final name = await promptName(
    context,
    title: 'Rename folder',
    action: 'Rename',
    initial: p.basename(folder.path),
  );
  if (name == null || !context.mounted) return;
  final open = session.recording;
  final openInside = open != null && open.file.parent.path == folder.path;
  try {
    final renamed = session.library.renameFolder(folder, name);
    session.imports.moved(p.basename(folder.path), p.basename(renamed.path));
    unawaited(
      ImportPresets(session.settings)
          .folderRenamed(p.basename(folder.path), p.basename(renamed.path)),
    );
    if (openInside) {
      await session.reopenAt(
        File(p.join(renamed.path, p.basename(open.file.path))),
      );
    }
  } on LibraryException catch (e) {
    showNotice(e.message);
  }
}

/// Moves [folder] and everything in it to the trash and offers to undo it.
Future<void> trashFolder(
  BuildContext context,
  Session session,
  Directory folder,
  VoidCallback onChanged,
) async {
  if (_blockedByJob(context, session.folderBusy(folder))) return;
  if (session.recording?.file.parent.path == folder.path) await session.close();
  final name = p.basename(folder.path);
  final trash = Trash(session.library)..trashFolder(folder);
  session.imports.moved(name, null);
  if (!context.mounted) return;
  showNotice(
    'Moved $name to trash',
    action: (
      label: 'Undo',
      onPressed: () {
        final item = trash.items().firstWhere(
          (i) => i.isFolder && i.name == name,
        );
        trash.restore(item);
        onChanged();
      },
    ),
  );
}
