import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('thoth/share');

/// Calls [onFiles] with the files other apps share into this one, copied into
/// the app's cache, and the number of shared files that could not be read,
/// and [onText] with text they share. Calls [onCopying] with how many shared
/// files are still being copied. Covers a share that launched the app and
/// later ones.
void listenForShares({
  required void Function(List<File> files, int unreadable) onFiles,
  required void Function(String text) onText,
  required void Function(int count) onCopying,
}) {
  Future<void> deliver() async {
    onCopying(await _channel.invokeMethod<int>('copying') ?? 0);
    final text = await _channel.invokeMethod<String>('takeText');
    if (text != null) onText(text);
    final paths =
        await _channel.invokeListMethod<String>('takePending') ?? const [];
    if (paths.isEmpty) return;
    final readable = paths.where((path) => path.isNotEmpty);
    onFiles([
      for (final path in readable) File(path),
    ], paths.length - readable.length);
  }

  _channel.setMethodCallHandler((call) async {
    if (call.method == 'shared') await deliver();
  });
  deliver();
}
