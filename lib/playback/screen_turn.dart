import 'package:flutter/services.dart';

const _channel = MethodChannel('thoth/screen');

/// Turns the screen to landscape, whichever way up the phone is held, also
/// when auto-rotate is off.
Future<void> turnToLandscape() => _channel.invokeMethod('landscape');
