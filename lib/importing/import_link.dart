import 'package:material_ui/material_ui.dart';

import '../session.dart';
import '../ui/notice.dart';
import 'import_sheet.dart';
import 'link_import.dart';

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
  if (choice == null || link == null) return null;
  if (!context.mounted) {
    if (link case ReadingLink(:final read)) read.cancel();
    return null;
  }

  final folder = choice.folder ?? session.library.root;
  final named = choice.name.isNotEmpty;
  final name = named
      ? choice.name
      : session.linkImports.freeName(folder, link.suggestedName);
  final problem = session.linkImports.newNameProblem(folder, name);
  if (problem != null) {
    if (link case ReadingLink(:final read)) read.cancel();
    showNotice(problem);
    return null;
  }
  final job = session.linkImports.start(
    link,
    folder,
    name,
    plan: choice.plan,
    named: named,
  );
  onStarted?.call(job);
  return job;
}
