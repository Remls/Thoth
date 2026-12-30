import 'package:flutter/services.dart';

import 'notice.dart';

const _clipboard = MethodChannel('thoth/clipboard');

/// Copies [text], and shows [notice] when the system does not show that
/// something was copied. Clipboard previews hide a [secret].
Future<void> copyText(
  String text, {
  required String notice,
  bool secret = false,
}) async {
  final shown = await _clipboard.invokeMethod<bool>('copy', {
    'text': text,
    'secret': secret,
  });
  if (shown != true) showNotice(notice);
}
