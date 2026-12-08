import 'dart:io';

import 'package:flutter/services.dart';

const _channel = MethodChannel('obd2tech/recording');

/// On Android, starts or stops the foreground service (`RecordingService.kt`)
/// that keeps the app running and the CPU awake while a session records
/// with the screen off or another app in front. Does nothing elsewhere:
/// desktop apps are not suspended. [location] says the session also records
/// GPS, which Android allows in the background only for a service that
/// declares it.
Future<void> backgroundRecording(bool on, {bool location = false}) async {
  if (!Platform.isAndroid) return;
  try {
    await _channel.invokeMethod<void>(on ? 'start' : 'stop', {
      'location': location,
    });
  } on PlatformException {
    // Recording still works in the foreground; nothing useful to report.
  } on MissingPluginException {
    // Widget tests.
  }
}
