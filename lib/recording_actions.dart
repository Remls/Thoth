import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import 'combine_screen.dart';
import 'library.dart';
import 'library_actions.dart' as actions;
import 'library_list.dart';
import 'notice.dart';
import 'rechunk.dart';
import 'save_trim_screen.dart';
import 'session.dart';
import 'share_sheet.dart';
import 'share_video.dart';
import 'split_screen.dart';

/// Opens the combine screen for [folder] with [preselected] ticked. Resolves
/// to the combined recording, or null when nothing was combined.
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

/// The folder [recordings] can be combined in: the one they all sit in when
/// there are at least two, else null.
Directory? combineFolderOf(List<Recording> recordings) {
  final folders = {for (final r in recordings) r.file.parent.path};
  return recordings.length > 1 && folders.length == 1
      ? recordings.first.file.parent
      : null;
}

/// Runs [action] on [recording]. Resolves to the recording a trim,
/// split or combine produced, or null. [onChanged] is called when an undone trash
/// changes the library. A shared video and the trim screen start with
/// [subtitles].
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
      if (recording.importedFrom case final url?) await _openLink(url);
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

Future<void> _openLink(String url) async {
  var opened = false;
  try {
    opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
  } on PlatformException {
    opened = false;
  }
  if (!opened) showFailure('Could not open the link');
}
