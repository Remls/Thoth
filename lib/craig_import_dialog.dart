import 'package:material_ui/material_ui.dart';

import 'craig.dart';
import 'craig_import.dart';
import 'import_sheet.dart';
import 'job.dart';
import 'job_panel.dart';
import 'notice.dart';
import 'session.dart';

/// The name offered for a Craig recording that began at [start].
String craigRecordingName(DateTime? start) {
  if (start == null) return 'Craig recording';
  String two(int v) => v.toString().padLeft(2, '0');
  return 'Craig ${start.year}-${two(start.month)}-${two(start.day)} '
      '${two(start.hour)}.${two(start.minute)}';
}

/// Asks for a link, starting with [text], a name, a folder and the steps to
/// run afterwards, then starts importing the recording, calls [onStarted]
/// with the job, and shows its progress. Resolves to the job once the
/// progress closes, still running if the user hid it, or to null when
/// nothing started.
Future<CraigImportJob?> importLink(
  BuildContext context,
  Session session, {
  String text = '',
  ValueChanged<CraigImportJob>? onStarted,
}) async {
  final client = session.httpClient();
  final ImportChoice? choice;
  try {
    choice = await showImportSheet(
      context,
      session,
      title: 'Import link',
      craig: CraigClient(client),
      linkText: text,
    );
  } finally {
    client.close();
  }
  final link = choice?.link;
  if (choice == null || link == null || !context.mounted) return null;

  final folder = choice.folder ?? session.library.root;
  final problem = session.craigImportProblem(folder, choice.name);
  if (problem != null) {
    showNotice(problem);
    return null;
  }
  final job = session.startCraigImport(
    link.link,
    folder,
    choice.name,
    plan: choice.plan,
  );
  onStarted?.call(job);
  await showCraigImportProgress(context, job);
  return job;
}

/// Shows how [job] is getting on until it ends or the user hides it.
Future<void> showCraigImportProgress(
  BuildContext context,
  CraigImportJob job,
) => showJobProgress(
  context,
  job,
  title: 'Importing from Craig',
  canHide: true,
  showElapsed: true,
);

/// What became of [job], once it has ended.
String craigImportEnding(CraigImportJob job) => switch (job.state) {
  JobState.done => 'Imported ${job.outputStem}',
  JobState.failed => 'Import failed: ${job.error}',
  _ => 'Import cancelled',
};
