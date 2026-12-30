import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Asks [title], with the [action] button in the error color when
/// [destructive]. Resolves to whether it was confirmed.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
  bool destructive = false,
}) async {
  final colors = Theme.of(context).colorScheme;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: destructive
              ? FilledButton.styleFrom(
                  backgroundColor: colors.error,
                  foregroundColor: colors.onError,
                )
              : null,
          onPressed: () => Navigator.pop(context, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}

/// Asks before replacing generated content.
Future<bool> confirmRegenerate(
  BuildContext context, {
  required String what,
  Widget? options,
}) => confirmWithOptions(
  context,
  title: 'Regenerate $what?',
  body: 'The current $what is replaced when the new one finishes.',
  action: 'Regenerate',
  options: options,
);

/// Asks [title] with [options] to set first. Resolves to whether it was
/// confirmed.
Future<bool> confirmWithOptions(
  BuildContext context, {
  required String title,
  String? body,
  required String action,
  Widget? options,
}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: .min,
          crossAxisAlignment: .start,
          children: [
            if (body != null) ...[Text(body), const SizedBox(height: 12)],
            ?options,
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
    ),
  );
  return confirmed == true;
}
