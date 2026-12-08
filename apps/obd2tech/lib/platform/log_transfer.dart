import 'dart:io';

import 'package:flutter/services.dart';
import 'package:obd2_log/obd2_log.dart';
import 'package:path/path.dart' as p;

const _channel = MethodChannel('obd2tech/files');

/// The shared folder Android copies go to, as the user sees it.
const documentsFolderName = 'Documents/Hangar18';

/// On Android, copies a log into the shared `Documents/Hangar18` folder,
/// which a file manager, a sync app or a USB cable can reach (the app's own
/// folder is hidden from all three on recent Android). Needs no permission:
/// the app only ever touches files it put there itself.
///
/// Returns null when the copy is there (new or already), otherwise why not.
Future<String?> copyLogToDocuments(File log) async {
  if (!Platform.isAndroid) return 'only on Android';
  try {
    await _channel.invokeMethod<String>('copyToDocuments', {
      'path': log.path,
      'name': p.basename(log.path),
    });
    return null;
  } on PlatformException catch (e) {
    return e.message ?? e.code;
  } on MissingPluginException {
    return 'not available';
  }
}

/// Copies every log in [from] that [into] does not have yet (or has a
/// shorter copy of: a log shared mid-session and again when it ended).
/// Returns how many were brought in.
Future<int> importLogs(Directory from, Directory into) async {
  if (!await from.exists()) {
    throw FileSystemException('The folder does not exist', from.path);
  }
  if (p.equals(from.path, into.path)) return 0;
  var count = 0;
  await for (final e in from.list()) {
    if (e is! File || !e.path.endsWith(logFileSuffix)) continue;
    final target = File(p.join(into.path, p.basename(e.path)));
    final size = await e.length();
    if (await target.exists() && await target.length() >= size) continue;
    await e.copy(target.path);
    count++;
  }
  return count;
}
