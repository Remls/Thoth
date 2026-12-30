import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('thoth/files');

/// Saves a copy of [file] where the user chooses. Returns false when cancelled.
Future<bool> saveFileAs(File file, String name, String mimeType) async {
  final saved = await _channel.invokeMethod<bool>('saveAs', {
    'path': file.path,
    'name': name,
    'mimeType': mimeType,
  });
  return saved ?? false;
}
