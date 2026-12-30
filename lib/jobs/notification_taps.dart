import 'package:flutter/services.dart';

const _channel = MethodChannel('thoth/open');

/// What a tapped notification opens: the About page.
const aboutTap = 'about';

/// What a tapped notification opens, before a recording's path in the
/// library.
const recordingTap = 'recording:';

/// What a tapped notification opens, before the file name of a downloaded
/// update.
const installTap = 'install:';

/// What the last tapped notification opens, unless it was taken already.
Future<String?> takeNotificationTap() => _channel.invokeMethod<String>('take');

/// Calls [onTap] when a notification is tapped while the app runs.
void listenForNotificationTaps(VoidCallback onTap) =>
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'tapped') onTap();
    });
