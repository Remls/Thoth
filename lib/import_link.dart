import 'package:material_ui/material_ui.dart';

import 'import_sheet.dart';
import 'link_import.dart';
import 'notice.dart';
import 'session.dart';

/// Asks for a link, starting with [text], a name, a folder and the steps to
/// run afterwards, then starts importing the recording and calls
/// [onStarted] with the download. Resolves to the download, or to null
/// when nothing started.
Future<LinkImportJob?> importLink(
  BuildContext context,
  Session session, {
  String text = '',
  ValueChanged<LinkImportJob>? onStarted,
}) async {
  final choice = await showImportSheet(
    context,
    session,
    title: 'Import link',
    askLink: true,
    linkText: text,
  );
  final link = choice?.link;
  if (choice == null || link == null || !context.mounted) return null;

  final folder = choice.folder ?? session.library.root;
  final problem = session.linkImportProblem(folder, choice.name);
  if (problem != null) {
    showNotice(problem);
    return null;
  }
  final job = session.startLinkImport(
    link,
    folder,
    choice.name,
    plan: choice.plan,
  );
  onStarted?.call(job);
  return job;
}
