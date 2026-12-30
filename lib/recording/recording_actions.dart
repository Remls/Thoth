import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../editing/combine_screen.dart';
import '../editing/rechunk.dart';
import '../editing/save_trim_screen.dart';
import '../editing/split_screen.dart';
import '../export/share_sheet.dart';
import '../library/library.dart';
import '../library/library_actions.dart' as actions;
import '../library/library_list.dart';
import '../session.dart';
import '../subtitles/subtitle_tracks.dart';
import '../ui/open_link.dart';
import 'description_sheet.dart';

/// Combines recordings in [folder], starting with [preselected]. Resolves to
/// the result, or null when nothing was combined.
Future<File?> combineInFolder(
  BuildContext context,
  Session session,
  Directory folder,
  Set<String> preselected,
) {
  return Navigator.push<File>(
    context,
    MaterialPageRoute(
      builder: (_) => CombineScreen(
        session: session,
        folder: folder,
        preselected: preselected,
      ),
    ),
  );
}

/// Every recording in [section] when they share one format, else none.
Set<String> allIfOneFormat(LibrarySection section) {
  final formats = {
    for (final r in section.recordings) p.extension(r.file.path).toLowerCase(),
  };
  return formats.length == 1
      ? {for (final r in section.recordings) r.file.path}
      : {};
}

/// The one folder all [recordings] sit in when there are at least two, else
/// null.
Directory? combineFolderOf(List<Recording> recordings) {
  final folders = {for (final r in recordings) r.file.parent.path};
  return recordings.length > 1 && folders.length == 1
      ? recordings.first.file.parent
      : null;
}

/// Runs [action] on [recording]. Resolves to the recording a trim, split or
/// combine made, or null. [onChanged] is called when moving to the trash is
/// undone.
Future<File?> runRecordingAction(
  BuildContext context,
  Session session,
  Recording recording,
  RecordingAction action,
  VoidCallback onChanged, {
  SubtitleTrack? subtitles,
}) async {
  switch (action) {
    case RecordingAction.share:
      await showShareSheet(context, session, recording, subtitles: subtitles);
    case RecordingAction.openLink:
      if (recording.importedFrom case final url?) await openLink(url);
    case RecordingAction.description:
      await showDescriptionSheet(context, session, recording);
    case RecordingAction.trim:
      return trimRecording(
        context,
        session,
        recording,
        onChanged,
        track: subtitles,
      );
    case RecordingAction.split:
      return Navigator.push<File>(
        context,
        MaterialPageRoute(
          builder: (_) => SplitScreen(session: session, recording: recording),
        ),
      );
    case RecordingAction.combine:
      return combineInFolder(context, session, recording.file.parent, {
        for (final f in familyMembers(recording.file)) f.path,
      });
    case RecordingAction.rename:
      await actions.renameRecording(context, session, recording);
    case RecordingAction.move:
      await actions.moveRecordings(context, session, [recording]);
    case RecordingAction.trash:
      await actions.trashRecordings(context, session, [recording], onChanged);
  }
  return null;
}
