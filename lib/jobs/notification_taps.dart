import 'package:flutter/services.dart';

const _channel = MethodChannel('thoth/open');

/// What a tapped notification opens: the About page.
const aboutTap = 'about';

/// Followed by the recording's path in the library.
const recordingTap = 'recording:';

/// Followed by the recording's path in the library, to choose which of its
/// detected texts to read.
const detectedTap = 'detected:';

/// Followed by the update's file name.
const installTap = 'install:';

/// What the last tapped notification opens, once.
Future<String?> takeNotificationTap() => _channel.invokeMethod<String>('take');

/// For taps while the app runs.
void listenForNotificationTaps(VoidCallback onTap) =>
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'tapped') onTap();
    });
