import 'package:material_symbols_icons/symbols.dart';
import 'package:material_ui/material_ui.dart';

import '../languages/languages.dart';
import '../library/library.dart';
import '../library/recording_meta.dart';
import '../session.dart';
import '../ui/confirm_dialog.dart';
import '../ui/copy_text.dart';
import '../ui/sheet.dart';

final _letter = RegExp(r'\p{L}', unicode: true);

/// Shows the title and description of the video [recording] is from, to copy or
/// delete.
Future<void> showDescriptionSheet(
  BuildContext context,
  Session session,
  Recording recording,
) {
  final meta = readMeta(session.library, recording.file);
  final title = meta.originalTitle;
  final description = meta.description;
  return showSheet<void>(
    context,
    builder: (context) {
      final theme = Theme.of(context);
      Widget text(String text, TextStyle? style) => Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: SelectableText(
          text,
          style: style,
          textDirection: lineIsRtl(_letter.stringMatch(text) ?? '', rtl: false)
              ? .rtl
              : .ltr,
        ),
      );
      return SheetBody(
        title: 'Description',
        trailing: Row(
          mainAxisSize: .min,
          children: [
            IconButton(
              tooltip: 'Copy',
              onPressed: () => copyText(
                [?title, if (description.isNotEmpty) description].join('\n\n'),
                notice: 'Copied the description',
              ),
              icon: const Icon(Symbols.content_copy),
            ),
            IconButton(
              tooltip: 'Delete',
              onPressed: () async {
                final delete = await confirmAction(
                  context,
                  title: 'Delete the description?',
                  body:
                      'The title and description from the site will no longer '
                      'be sent with prompts. This cannot be undone.',
                  action: 'Delete',
                  destructive: true,
                );
                if (!delete) return;
                session.deleteDescription();
                if (context.mounted) Navigator.pop(context);
              },
              icon: const Icon(Symbols.delete),
            ),
          ],
        ),
        children: [
          if (title != null) text(title, theme.textTheme.titleMedium),
          if (description.isNotEmpty)
            text(description, theme.textTheme.bodyMedium),
        ],
      );
    },
  );
}
